import Foundation
import simd

/// Reads the fields of one operation. The errors go back to the model, so they name what to correct.
private struct Reader {
    let item: AgentOperation
    let aliases: [String: UUID]

    func need<T>(_ value: T?, _ name: String) throws -> T {
        guard let value else { throw CADFailure.message("falta \(name) o no es válido.") }
        return value
    }

    func reference(_ text: String?, _ name: String) throws -> UUID {
        let text = try need(text, name)
        guard let id = aliases[text] ?? UUID(uuidString: text) else {
            throw CADFailure.message("\(name) «\(text)» no es un id ni un resultRef anterior.")
        }
        return id
    }

    var name: String? {
        let text = (item.name ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60)
        return text.isEmpty ? nil : String(text)
    }

    func target() throws -> UUID { try reference(item.target, "target") }
    func tool() throws -> UUID { try reference(item.tool, "tool") }

    func component() throws -> String {
        let levels = try need(item.component, "component").split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        guard levels.count <= 4, levels.allSatisfy({ (1...60).contains($0.count) }) else {
            throw CADFailure.message("component admite de uno a cuatro niveles separados por «/», cada uno de 1 a 60 caracteres.")
        }
        return levels.joined(separator: "/")
    }

    func plane() throws -> Plane {
        try need(Plane.allCases.first { $0.title == item.plane }, "plane (XY, XZ o YZ)")
    }

    func drillPlane() throws -> Plane {
        switch item.axis {
        case "+Z": .xy
        case "+Y": .xz
        case "+X": .yz
        default: throw CADFailure.message("axis debe ser +X, +Y o +Z.")
        }
    }

    func rotation() throws -> RotationAxis { try need(RotationAxis(rawValue: item.axis ?? ""), "axis (X, Y o Z)") }

    func pivot() throws -> SIMD3<Double> {
        let values = try need(item.pivotMm, "pivotMm")
        guard values.count == 3, values.allSatisfy({ abs($0) <= 10000 }) else {
            throw CADFailure.message("pivotMm necesita tres coordenadas [x,y,z].")
        }
        return SIMD3(values)
    }

    func motion() throws -> Placement {
        Placement(x: try need(item.dxMm, "dxMm"), y: try need(item.dyMm, "dyMm"), z: try need(item.dzMm, "dzMm"),
                  axis: try rotation(), degrees: try need(item.degrees, "degrees"))
    }

    func repetition() throws -> Repetition {
        let count = try need(item.count, "count")
        guard (2...128).contains(count) else { throw CADFailure.message("count debe estar entre 2 y 128.") }
        var step = try motion()
        step.pivot = try pivot()
        return Repetition(count: count, step: step, subtract: item.type == "pattern_subtract")
    }

    func profile(open: Bool = false, on support: SketchSupport? = nil) throws -> PolygonSketch {
        let points = try need(item.pointsMm, "pointsMm"), arcs = item.arcsDegrees ?? [], holes = item.holesMm ?? []
        guard ((open ? 2 : 3)...128).contains(points.count), points.allSatisfy({ $0.count == 2 }) else {
            throw CADFailure.message("pointsMm necesita de \(open ? 2 : 3) a 128 pares [u,v].")
        }
        let sides = points.count - (open ? 1 : 0)
        guard arcs.isEmpty || arcs.count == sides else {
            throw CADFailure.message("arcsDegrees debe estar vacío o tener \(sides) ángulos.")
        }
        guard holes.allSatisfy({ $0.count == 3 }) else { throw CADFailure.message("Cada hueco de holesMm es [u,v,radio].") }
        var sketch = PolygonSketch(vertices: points.enumerated().map { i, p in
            let arc = i < arcs.count && arcs[i] != 0 ? arcs[i] : nil
            return SketchVertex(position: SIMD2(p[0], p[1]), arcDegrees: arc)
        })
        sketch.openings = holes.map { SIMD3($0) }
        sketch.support = support
        if open { sketch.openPath = true }
        if support == nil { sketch.plane = try plane() }
        return sketch
    }

    func drilling() throws -> Drilling {
        let ring = item.type == "hole_ring"
        var pattern = Drilling(layout: ring ? .ring : .grid, plane: try drillPlane(), u: try need(item.xMm, "xMm"),
                               v: try need(item.yMm, "yMm"), diameter: try need(item.diameterMm, "diameterMm"))
        pattern.countersink = (item.countersinkMm ?? 0) == 0 ? nil : item.countersinkMm
        if ring {
            pattern.columns = try need(item.count, "count")
            pattern.radius = try need(item.radiusMm, "radiusMm")
            pattern.angle = item.degrees ?? 0
        } else {
            pattern.columns = try need(item.columns, "columns")
            pattern.rows = try need(item.rows, "rows")
            pattern.pitchU = try need(item.pitchUMm, "pitchUMm")
            pattern.pitchV = try need(item.pitchVMm, "pitchVMm")
        }
        return pattern
    }

    func sheet() throws -> SheetBend {
        let legs = try need(item.legsMm, "legsMm"), angles = try need(item.anglesDegrees, "anglesDegrees")
        guard (2...3).contains(legs.count), angles.count == legs.count - 1 else {
            throw CADFailure.message("create_sheet necesita dos o tres tramos y un ángulo por pliegue.")
        }
        let radius = try need(item.radiusMm, "radiusMm"), k = item.kFactor ?? 0.4
        var bend = SheetBend(a: legs[0], b: legs[1], width: try need(item.widthMm, "widthMm"),
                             thickness: try need(item.thicknessMm, "thicknessMm"), radius: radius, k: k)
        bend.angle = abs(angles[0])
        bend.down = angles[0] < 0
        if legs.count == 3 {
            bend.second = SheetFold(length: legs[2], degrees: abs(angles[1]), radius: radius, k: k, down: angles[1] < 0)
        }
        return bend
    }

    /// A closed (radius, height) outline turned around Z.
    private func turned(_ points: [SIMD2<Double>], arcs: [Double?] = []) -> [Feature] {
        var profile = PolygonSketch(vertices: points.enumerated().map { i, p in
            SketchVertex(position: p, arcDegrees: i < arcs.count ? arcs[i] : nil)
        })
        profile.plane = .xz
        let outline = Feature(operation: .polygon(profile))
        return [outline, Feature(operation: .revolve(outline.id, 360))]
    }

    /// The features that add up to this operation, the result last.
    func features() throws -> [Feature] {
        let operation: Operation
        switch item.type {
        case "create_box":
            operation = .box(try need(item.widthMm, "widthMm"), try need(item.lengthMm, "lengthMm"), try need(item.heightMm, "heightMm"))
        case "create_cylinder":
            operation = .cylinder(try need(item.radiusMm, "radiusMm"), try need(item.heightMm, "heightMm"))
        case "create_sphere":
            let r = try need(item.radiusMm, "radiusMm")
            return turned([[0, -r], [r, 0], [0, r]], arcs: [90, 90])
        case "create_cone":
            let r = try need(item.radiusMm, "radiusMm"), top = try need(item.topRadiusMm, "topRadiusMm")
            let h = try need(item.heightMm, "heightMm")
            guard r >= 0, top >= 0, max(r, top) > 0 else { throw CADFailure.message("Los radios del cono no pueden ser negativos.") }
            return turned([[0, 0]] + (r > 0 ? [[r, 0]] : []) + (top > 0 ? [[top, h]] : []) + [[0, h]])
        case "create_torus":
            let r = try need(item.radiusMm, "radiusMm"), t = try need(item.tubeRadiusMm, "tubeRadiusMm")
            guard t < r else { throw CADFailure.message("tubeRadiusMm debe ser menor que radiusMm.") }
            return turned([[r, -t], [r + t, 0], [r, t], [r - t, 0]], arcs: [90, 90, 90, 90])
        case "create_sketch":
            let plane = try plane(), u = try need(item.xMm, "xMm"), v = try need(item.yMm, "yMm")
            switch item.profile {
            case "circle": operation = .sketch(plane, true, u, v, try need(item.radiusMm, "radiusMm"), 0)
            case "rectangle": operation = .sketch(plane, false, u, v, try need(item.widthMm, "widthMm"), try need(item.lengthMm, "lengthMm"))
            default: throw CADFailure.message("profile debe ser rectangle o circle.")
            }
        case "create_ellipse":
            operation = .ellipse(try plane(), try need(item.xMm, "xMm"), try need(item.yMm, "yMm"),
                                 try need(item.radiusMm, "radiusMm"), try need(item.radiusVMm, "radiusVMm"))
        case "create_polygon": operation = .polygon(try profile())
        case "create_path": operation = .polygon(try profile(open: true))
        case "extrude":
            let height = try need(item.heightMm, "heightMm"), reverse = item.reverseMm ?? 0
            operation = reverse == 0 ? .extrude(try target(), height) : .twoSided(try target(), height, reverse)
        case "revolve": operation = .revolve(try target(), try need(item.degrees, "degrees"))
        case "loft": operation = .loft(try target(), try tool(), try need(item.heightMm, "heightMm"))
        case "sweep": operation = .sweep(try target(), try need(item.radiusMm, "radiusMm"))
        case "profile_sweep":
            operation = .profileSweep(section: SectionUse(sketch: try target(), offset: try need(item.offsetMm, "offsetMm")), path: try tool())
        case "guided_loft":
            let ids = try need(item.sectionIds, "sectionIds"), offsets = try need(item.offsetsMm, "offsetsMm")
            guard (2...32).contains(ids.count), offsets.count == ids.count else {
                throw CADFailure.message("guided_loft necesita de 2 a 32 secciones y un desfase por cada una.")
            }
            operation = .guidedLoft(sections: try ids.indices.map { SectionUse(sketch: try reference(ids[$0], "sectionIds"), offset: offsets[$0]) },
                                    guides: try need(item.guideIds, "guideIds").map { try reference($0, "guideIds") })
        case "emboss", "engrave":
            let support = SketchSupport(body: try target(), face: try need(item.faceNumber, "faceNumber"))
            let sketch = Feature(operation: .polygon(try profile(on: support)))
            return [sketch, Feature(operation: .relief(sketch.id, try need(item.depthMm, "depthMm"), item.type == "engrave"))]
        case "press_face":
            operation = .press(try target(), try need(item.faceNumber, "faceNumber"), try need(item.distanceMm, "distanceMm"))
        case "fillet", "chamfer", "shell":
            let kind = try need(DetailKind(rawValue: item.type), "type"), face = item.faceNumber ?? 0, edge = item.edgeNumber ?? 0
            guard item.faceNumber != 0, item.edgeNumber != 0,
                  [face > 0, edge > 0, item.allEdges == true].filter({ $0 }).count == 1, kind != .shell || face > 0 else {
                throw CADFailure.message("indica solo una cara, una arista o allEdges true.")
            }
            let size = switch kind {
            case .shell: try need(item.thicknessMm, "thicknessMm")
            case .fillet: try need(item.radiusMm, "radiusMm")
            case .chamfer: try need(item.distanceMm, "distanceMm")
            case .variableFillet, .asymmetricChamfer, .draft, .rib: throw CADFailure.message("tipo de operación desconocido.")
            }
            operation = .detail(try target(), Detail(kind: kind, face: face, edge: edge), size)
        case "variable_fillet":
            var detail = Detail(kind: .variableFillet, face: 0, edge: try need(item.edgeNumber.flatMap { $0 > 0 ? $0 : nil }, "edgeNumber"))
            let start = try need(item.startMm, "startMm")
            guard start.count == 3, start.allSatisfy({ abs($0) <= 10000 }) else { throw CADFailure.message("startMm necesita tres coordenadas [x,y,z].") }
            (detail.startMm, detail.second) = (start, try need(item.endRadiusMm, "endRadiusMm"))
            operation = .detail(try target(), detail, try need(item.radiusMm, "radiusMm"))
        case "asymmetric_chamfer":
            var detail = Detail(kind: .asymmetricChamfer, face: 0, edge: try need(item.edgeNumber.flatMap { $0 > 0 ? $0 : nil }, "edgeNumber"))
            detail.anchorNumber = try need(item.faceNumber.flatMap { $0 > 0 ? $0 : nil }, "faceNumber")
            detail.second = try need(item.distance2Mm, "distance2Mm")
            operation = .detail(try target(), detail, try need(item.distanceMm, "distanceMm"))
        case "draft_faces":
            let neutral = try need(item.neutralFaceNumber.flatMap { $0 > 0 ? $0 : nil }, "neutralFaceNumber")
            let numbers = try need(item.faceNumbers, "faceNumbers")
            guard !numbers.isEmpty, numbers.count <= 1000, numbers.allSatisfy({ $0 > 0 && $0 != neutral }),
                  Set(numbers).count == numbers.count else {
                throw CADFailure.message("faceNumbers necesita caras distintas entre sí y de la neutra.")
            }
            var detail = Detail(kind: .draft, face: neutral, edge: 0)
            detail.walls = numbers.sorted().map { Wall(face: $0) }
            detail.outward = try need(item.inward, "inward") ? nil : true
            operation = .detail(try target(), detail, try need(item.angleDegrees, "angleDegrees"))
        case "rib":
            var detail = Detail(kind: .rib, face: try need(item.faceNumber.flatMap { $0 > 0 ? $0 : nil }, "faceNumber"), edge: 0)
            detail.path = try tool()
            guard let side = ["left": 1, "center": 0, "right": -1][try need(item.side, "side")] else {
                throw CADFailure.message("side debe ser left, center o right.")
            }
            detail.side = side == 0 ? nil : side
            detail.reversed = try need(item.reversed, "reversed") ? true : nil
            let height = try need(item.heightMm, "heightMm")
            detail.second = height == 0 ? nil : height
            operation = .detail(try target(), detail, try need(item.thicknessMm, "thicknessMm"))
        case "linear_feature_pattern", "circular_feature_pattern", "curve_feature_pattern", "mirror_feature":
            var pattern = Distribution()
            func axis() throws -> RotationAxis { try need(RotationAxis(rawValue: item.axis ?? ""), "axis") }
            switch item.type {
            case "linear_feature_pattern":
                (pattern.kind, pattern.count, pattern.axis) = (.linear, try need(item.count, "count"), try axis())
                pattern.spacing = try need(item.distanceMm, "distanceMm")
            case "circular_feature_pattern":
                (pattern.kind, pattern.count, pattern.axis) = (.circular, try need(item.count, "count"), try axis())
                (pattern.angle, pattern.center) = (try need(item.degrees, "degrees"), try need(item.pivotMm, "pivotMm"))
            case "curve_feature_pattern":
                (pattern.kind, pattern.count, pattern.path) = (.curve, try need(item.count, "count"), try tool())
                pattern.follow = try need(item.follow, "follow") ? true : nil
                pattern.reversed = try need(item.reversed, "reversed") ? true : nil
            default:
                (pattern.kind, pattern.count, pattern.axis) = (.mirror, 2, try axis())
                pattern.offset = try need(item.offsetMm, "offsetMm")
            }
            operation = .featurePattern(seed: try target(), distribution: pattern)
        case "through_hole":
            operation = .hole(try target(), try drillPlane(), try need(item.xMm, "xMm"), try need(item.yMm, "yMm"),
                              try need(item.diameterMm, "diameterMm"))
        case "hole_grid", "hole_ring": operation = .drill(try target(), try drilling())
        case "transform":
            var motion = try motion()
            motion.copy = try need(item.copy, "copy")
            operation = .transform(try target(), motion)
        case "rotate_about":
            operation = .transform(try target(), Placement(axis: try rotation(), degrees: try need(item.degrees, "degrees"),
                                                           copy: try need(item.copy, "copy"), pivot: try pivot()))
        case "mirror": operation = .mirror(try target(), try plane(), try need(item.offsetMm, "offsetMm"))
        case "union": operation = .fuse(try target(), try tool())
        case "intersect": operation = .common(try target(), try tool())
        case "subtract": operation = .cut(try target(), try tool())
        case "pattern_union", "pattern_subtract": operation = .pattern(try target(), try tool(), try repetition())
        case "pattern_copies":
            let source = try target(), pattern = try repetition()
            return (1..<pattern.count).map { i in
                var motion = pattern.placement(i)
                motion.copy = true
                return Feature(operation: .transform(source, motion))
            }
        case "align":
            operation = .mate(try target(), try tool(), try rotation(), try need(item.gapMm, "gapMm"))
        case "create_gear":
            operation = .gear(SpurGear(teeth: try need(item.teeth, "teeth"), module: try need(item.moduleMm, "moduleMm"),
                                       thickness: try need(item.thicknessMm, "thicknessMm"), bore: try need(item.boreMm, "boreMm")))
        case "mesh_gears": operation = .transmission(try target(), try tool(), try need(item.degrees, "degrees"))
        case "create_bearing":
            operation = .bearing(Bearing(bore: try need(item.boreMm, "boreMm"), outer: try need(item.outerMm, "outerMm"),
                                         width: try need(item.widthMm, "widthMm"), ball: try need(item.ballMm, "ballMm"),
                                         count: try need(item.count, "count")))
        case "create_fastener":
            let parts: [String: Fastener] = ["bolt": .bolt, "nut": .nut, "washer": .washer, "stud": .stud]
            operation = .hardware(try need(parts[item.part ?? ""], "part"),
                                  try need(item.metric.flatMap(Metric.init), "metric (3, 4, 5, 6, 8 o 10)"), item.lengthMm ?? 16)
        case "create_sheet": operation = .bend(try sheet())
        default: throw CADFailure.message("tipo de operación desconocido.")
        }
        return [Feature(operation: operation)]
    }

    /// One measure of an existing operation.
    func parameter(of original: Operation) throws -> Operation {
        let value = try need(item.valueMm, "valueMm")
        switch (original, item.parameter) {
        case (.box(_, let y, let z), "width"): return .box(value, y, z)
        case (.box(let x, _, let z), "length"): return .box(x, value, z)
        case (.box(let x, let y, _), "height"): return .box(x, y, value)
        case (.cylinder(_, let h), "radius"): return .cylinder(value, h)
        case (.cylinder(let r, _), "height"): return .cylinder(r, value)
        case (.detail(let target, let detail, _), let name) where name == detail.kind.parameterName: return .detail(target, detail, value)
        case (.detail(let target, var detail, let size), let name?) where name == detail.kind.secondParameterName:
            detail.second = value
            return .detail(target, detail, size)
        case (.featurePattern(let seed, var pattern), "distance") where pattern.kind == .linear:
            pattern.spacing = value
            return .featurePattern(seed: seed, distribution: pattern)
        case (.featurePattern(let seed, var pattern), "angle") where pattern.kind == .circular:
            pattern.angle = value
            return .featurePattern(seed: seed, distribution: pattern)
        case (.extrude(let sketch, _), "height"): return .extrude(sketch, value)
        case (.hole(let target, let plane, let u, let v, _), "diameter"): return .hole(target, plane, u, v, value)
        default:
            throw CADFailure.message("esa medida no se cambia con set_parameter. Envía la operación completa con resultRef igual a su id.")
        }
    }
}

private extension Project {
    func index(of id: UUID?, _ name: String) throws -> Int {
        guard let index = features.firstIndex(where: { $0.id == id }) else {
            throw CADFailure.message("\(name) no corresponde a ninguna operación.")
        }
        return index
    }

    /// Later operations go on from what `feature` was built on.
    mutating func remove(_ feature: Feature) throws {
        let base = feature.operation.worked.first
        for i in features.indices where features[i].operation.inputs.contains(feature.id) {
            guard let base else { throw CADFailure.message("otra operación depende de \(feature.title).") }
            features[i].operation = try features[i].operation.replacing(feature.id, with: base)
        }
        features.removeAll { $0.id == feature.id }
    }

    /// Removes an operation and whatever only existed for it.
    mutating func removeTree(_ id: UUID) throws {
        let feature = features[try index(of: id, "target")]
        guard !features.contains(where: { $0.operation.inputs.contains(id) }) else {
            // shortcut: a body others were built from stays, delete those first
            throw CADFailure.message("otra operación depende de \(feature.title).")
        }
        features.removeAll { $0.id == id }
        // A projected body is there for itself, not for the sketch.
        for input in feature.operation.worked where features.contains(where: { $0.id == input })
            && !features.contains(where: { $0.operation.inputs.contains(input) }) {
            try removeTree(input)
        }
    }
}

extension Project {
    /// `title` groups the new steps in the history.
    ///
    /// Faces and edges of a body that was already here have the numbers of this project, whatever earlier operations change.
    func applying(_ operations: [AgentOperation], title: String? = nil) throws -> Project {
        var result = self, pinning: ((Operation) throws -> Operation)?
        let shown = Set(features.map(\.id))
        func pin(_ operation: Operation) throws -> Operation {
            guard operations.count > 1, let body = operation.selection?.body, shown.contains(body) else { return operation }
            if pinning == nil { pinning = try Kernel.pinning(self) }
            return try pinning!(operation)
        }
        var aliases: [String: UUID] = [:]
        for (number, item) in operations.enumerated() {
            do { try result.apply(item, &aliases, pin) } catch {
                throw CADFailure.message("Operación \(number + 1) (\(item.type)): \(error.localizedDescription)")
            }
        }
        if var list = result.configurations {
            let remaining = Set(result.features.map(\.id))
            for i in list.others.indices { list.others[i].suppressed.formIntersection(remaining) }
            result.configurations = list
        }
        if let title {
            let old = Set(features.map(\.id)), batch = Batch(title: String(title.prefix(60)))
            for i in result.features.indices where !old.contains(result.features[i].id) { result.features[i].batch = batch }
        }
        return result
    }

    private mutating func apply(_ item: AgentOperation, _ aliases: inout [String: UUID], _ pin: (Operation) throws -> Operation) throws {
        let reader = Reader(item: item, aliases: aliases)
        switch item.type {
        case "set_variables":
            let source = try reader.need(item.variables, "variables")
            _ = try Variables(source)
            variables = source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : source
            schemaVersion = Self.currentVersion
        case "set_formula":
            let i = try index(of: reader.target(), "target")
            var key = try reader.need(item.parameter, "parameter")
            if key.hasPrefix("c."), let id = UUID(uuidString: String(key.dropFirst(2))) { key = "c." + id.uuidString }
            let source = try reader.need(item.expression, "expression").trimmingCharacters(in: .whitespacesAndNewlines)
            var formulas = features[i].formulas ?? [:]
            if source.isEmpty {
                guard let old = formulas.removeValue(forKey: key) else { throw CADFailure.message("Esa medida no tiene fórmula.") }
                features[i].operation = try features[i].operation.resolving([key: old], in: Variables(variables))
            } else {
                formulas[key] = source
                features[i].operation = try features[i].operation.resolving([key: source], in: Variables(variables))
            }
            features[i].formulas = formulas.isEmpty ? nil : formulas
            schemaVersion = Self.currentVersion
        case "set_suppressed":
            let i = try index(of: reader.target(), "target")
            let suppress = try reader.need(item.suppressed, "suppressed")
            features[i].suppressed = suppress ? true : nil
            if !suppress, let origin = StepGraph(self).suppressedBy[features[i].id],
               let cause = features.first(where: { $0.id == origin }) {
                throw CADFailure.message("Reactiva antes «\(cause.title)».")
            }
            schemaVersion = Self.currentVersion
        case "create_configuration":
            self = try configured(.create(reader.need(item.name, "name")))
        case "rename_configuration":
            self = try configured(.rename(reader.need(item.name, "name")))
        case "activate_configuration":
            self = try configured(.activate(reader.need(item.name, "name")))
        case "delete_configuration":
            let replacement = try reader.need(item.replacement, "replacement")
            self = try configured(.delete(reader.need(item.name, "name"), replacement: replacement.isEmpty ? nil : replacement))
        case "set_parameter":
            let i = try index(of: item.featureId, "featureId")
            let key: String
            if case .detail(_, let detail, _) = features[i].operation {
                key = detail.kind == .draft ? "angle" : detail.kind == .rib ? item.parameter ?? ""
                    : item.parameter != nil && item.parameter == detail.kind.secondParameterName ? "size2" : "size"
            } else { key = item.parameter ?? "" }
            guard features[i].formulas?[key] == nil else {
                throw CADFailure.message("La medida tiene una fórmula. Cambia la variable o desvincúlala con set_formula.")
            }
            features[i].operation = try reader.parameter(of: features[i].operation)
        case "set_material":
            let i = try index(of: reader.target(), "target")
            let material = PhysicalMaterial(name: try reader.need(item.materialName, "materialName"),
                                            density: try reader.need(item.densityGcm3, "densityGcm3"),
                                            youngModulus: (item.youngGPa ?? 0) == 0 ? nil : item.youngGPa)
            try material.validate()
            features[i].material = material
        case "set_finish":
            features[try index(of: reader.target(), "target")].finish = try reader.need(Finish(rawValue: item.finish ?? ""), "finish")
        case "set_component": features[try index(of: reader.target(), "target")].component = try reader.component()
        case "update_copies":
            let id = try reader.target()
            _ = try index(of: id, "target")
            if let feature = features.first(where: { $0.id == id }), feature.formulas != nil,
               let source = reshaped(by: feature), originals[source] != source {
                throw CADFailure.message("Aplica la fórmula en la pieza original para cambiar todas las copias.")
            }
            let result = try updatingCopies(of: id)
            self = result.project
            // Later operations mean the piece the step was on, not the one it moved to.
            for (alias, step) in aliases where step == id { aliases[alias] = result.piece }
        case "rename": features[try index(of: item.featureId, "featureId")].name = try reader.need(reader.name, "name")
        case "remove_feature": try remove(features[try index(of: item.featureId, "featureId")])
        case "delete_body": try removeTree(reader.target())
        default:
            var added = try reader.features()
            for i in added.indices { added[i].operation = try pin(added[i].operation) }
            if item.type == "pattern_copies" {
                for i in added.indices { added[i].name = reader.name.map { "\($0) \(i + 2)" } }
            } else { added[added.count - 1].name = reader.name }
            if let alias = item.resultRef {
                if let id = UUID(uuidString: alias) {
                    let i = try index(of: id, "resultRef")
                    guard added.count == 1 else { throw CADFailure.message("no puede sustituir a una operación existente.") }
                    guard features[i].formulas == nil else {
                        throw CADFailure.message("El paso tiene fórmulas. Edita sus variables o desvincula las medidas antes de sustituirlo.")
                    }
                    switch (features[i].operation, added[0].operation) {
                    case (.polygon(let old), .polygon(var profile)):
                        profile.keepIDs(of: old)
                        guard profile.keepsContours(of: old) else {
                            throw CADFailure.message("No se puede saber qué puntos del perfil nuevo pertenecen a cada uno de los contornos o a la geometría de construcción del boceto. Envía los mismos puntos, sin moverlos y en el mismo orden, y conserva sus círculos, o pide al usuario que lo edite.")
                        }
                        try profile.keepProjections(of: old)
                        try profile.keepConstraints(of: old)
                        try profile.checkKeptSplines(of: old)
                        added[0].operation = .polygon(profile)
                    case (.path3D, _):
                        throw CADFailure.message("Esta operación eliminaría la trayectoria 3D, que no puedes crear ni cambiar. Pide al usuario que la edite en el editor de trayectorias.")
                    case (.polygon(let old), _) where old.hasSplines:
                        throw CADFailure.message("El boceto tiene splines y esta operación las eliminaría. Envía un perfil que las conserve.")
                    case (.polygon(let old), _) where old.constraints?.isEmpty == false || !old.ruledVertices.isEmpty:
                        throw CADFailure.message("El boceto tiene restricciones y esta operación las eliminaría. Envía un perfil que las conserve.")
                    case (.drill(_, let old), .drill(let body, var pattern)):
                        pattern.quarters = old.quarters
                        added[0].operation = .drill(body, pattern)
                    case (.polygon(let old), _) where old.hasContoursOrConstruction || old.projections != nil:
                        throw CADFailure.message("El boceto tiene contornos o geometría de construcción y esta operación los eliminaría. Envía un perfil que los conserve.")
                    default: break
                    }
                    // The chosen region belongs to the profile it was chosen on.
                    if features[i].operation.inputs.first != added[0].operation.inputs.first { features[i].regions = nil }
                    features[i].operation = added[0].operation
                    features[i].name = reader.name ?? features[i].name
                    return
                }
                guard !alias.isEmpty, alias.count <= 64, aliases[alias] == nil else {
                    throw CADFailure.message("resultRef debe ser único y tener de 1 a 64 caracteres.")
                }
                aliases[alias] = added.last?.id
            }
            features += added
        }
    }
}
