import Foundation
import OtriformEngine
import simd

/// The part of phase 27 that only shows inside the document. The edits a user makes are in ReferenceChecks.swift.
@MainActor
func checkDocumentReferences() async throws {
    try checkRewrittenSteps()
    try checkReplacedSolids()
    try checkTurnedDrillings()
    try checkFormedParts()
    try checkTurnedTwins()
    try checkLoneNumbers()
    try await checkSharedContext()
    print("Document references: rewritten profiles, replaced steps, turned patterns, fasteners, lone numbers and context passed.")
}

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: String = "", line: UInt = #line) throws {
    let passed = try condition()
    if !passed { FileHandle.standardError.write(Data("DocumentReferenceChecks.swift:\(line) \(what)\n".utf8)) }
    precondition(passed, what, line: line)
}

private func stops(_ step: String, line: UInt = #line, _ action: () throws -> Any) throws {
    var issue: String?
    do { _ = try action() } catch { issue = error.localizedDescription }
    try expect(issue?.contains(step) == true, "\(step): \(issue ?? "accepted")", line: line)
}

private func open(_ features: [Feature]) throws -> Project { try Kernel.regenerate(Project(features: features)).project }

private func propose(_ json: String, on project: Project) throws -> Project {
    try Kernel.regenerate(project.applying(JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8))), from: project, needed: Set(project.features.map(\.id))).project
}

private func replace(_ feature: Feature, with operation: Operation, in project: Project) throws -> Project {
    var next = project
    next.features[next.features.firstIndex { $0.id == feature.id }!].operation = operation
    return try Kernel.regenerate(next, from: project, needed: Set(project.features.map(\.id))).project
}

private func box(_ project: Project, _ i: Int = 0) throws -> (low: SIMD3<Float>, high: SIMD3<Float>, volume: Double) {
    let body = try Kernel.bodies(project)[i]
    return (body.minimum, body.maximum, body.volume)
}

/// Number of the face, or of the edge, whose mesh has these bounds.
private func number(edge: Bool = false, _ low: SIMD3<Float>, _ high: SIMD3<Float>, of body: Body, line: UInt = #line) throws -> UInt32 {
    let found = bounds(edge ? body.outlines : body.vertices).filter { near($0.value.low, low) && near($0.value.high, high) }
    try expect(found.count == 1, "\(found.count) candidates", line: line)
    return found.first!.key + (edge ? 0 : 1)
}

private func bounds(_ points: [FXVertex]) -> [UInt32: (low: SIMD3<Float>, high: SIMD3<Float>)] {
    Dictionary(grouping: points, by: \.face).mapValues { group in
        let p = group.map { SIMD3($0.x, $0.y, $0.z) }
        return (p.reduce(p[0], simd_min), p.reduce(p[0], simd_max))
    }
}

/// Centers of the round edges of this diameter.
private func circles(_ diameter: Float, in body: Body) -> [SIMD3<Float>] {
    let wanted = diameter * Float(2).squareRoot()
    return bounds(body.outlines).values.filter { abs(length($0.high - $0.low) - wanted) < 0.01 }.map { ($0.low + $0.high) / 2 }
}

private func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool { length(a - b) < 0.01 }

private func rectangle(_ w: Double, _ h: Double) -> PolygonSketch {
    PolygonSketch(vertices: [[0, 0], [w, 0], [w, h], [0, h]].map { SketchVertex(position: $0) })
}

private func checkRewrittenSteps() throws {
    // The assistant sends the whole profile again to change it.
    let profile = Feature(operation: .polygon(rectangle(60, 40))), plate = Feature(operation: .extrude(profile.id, 10))
    let base = try open([profile, plate])
    let right = try number([60, 0, 0], [60, 40, 10], of: Kernel.bodies(base)[0])
    let project = try open(base.features + [Feature(operation: .press(plate.id, right, 5), name: "Lado")])
    func rewrite(_ points: String, holes: String = "[]") throws -> Project {
        try propose(#"[{"type":"create_polygon","resultRef":"\#(profile.id)","plane":"XY","pointsMm":\#(points),"arcsDegrees":[],"holesMm":\#(holes)}]"#, on: project)
    }
    try expect(near(box(rewrite("[[0,0],[80,0],[80,40],[0,40]]")).high, [85, 40, 10]))
    try expect(near(box(rewrite("[[0,0],[60,-10],[60,40],[0,40]]")).high, [65, 40, 10]))
    try expect(near(box(rewrite("[[0,0],[30,-10],[60,0],[60,40],[0,40]]")).high, [65, 40, 10]))
    try expect(near(box(rewrite("[[60,0],[60,40],[0,40],[0,0]]")).high, [65, 40, 10]))
    try expect(near(box(rewrite("[[0,0],[60,0],[60,40],[0,40]]", holes: "[[30,20,5]]")).high, [65, 40, 10]))
    // Backwards, the side that begins at the same point is another one.
    try stops("Lado") { try rewrite("[[0,40],[60,40],[60,0],[0,0]]") }
    // All the points move and the first one is another corner: nothing says which side is which.
    try stops("Lado") { try rewrite("[[81,1],[81,41],[1,41],[1,1]]") }

    // Removing a step must not turn the names it gave into those of the step before.
    let hole = Feature(operation: .hole(plate.id, .xy, 30, 20, 8))
    let drilled = try open([profile, plate, hole])
    let wall = try number([26, 16, 0], [34, 24, 10], of: Kernel.bodies(drilled)[0])
    let pressed = try Kernel.pinning(drilled)(.press(hole.id, wall, 5)), moved = try pressed.replacing(hole.id, with: plate.id)
    let names = pressed.selection!.faceReference!
    try expect(names.names.allSatisfy { $0.step == hole.id })
    try expect(moved.selection?.body == plate.id && moved.selection?.faceReference == names)
    let rim = try Kernel.pinning(drilled)(.detail(hole.id, Detail(kind: .fillet, face: 0, edge: number(edge: true, [26, 16, 10], [34, 24, 10], of: Kernel.bodies(drilled)[0])), 1))
    try expect(rim.replacing(hole.id, with: plate.id).selection?.edgeReference == rim.selection?.edgeReference)

    // The columns of a grid and the holes of a ring are counted in different ways.
    let slab = Feature(operation: .box(100, 60, 10))
    var grid = Drilling(u: 50, v: 30, diameter: 6)
    grid.pitchU = 30
    let holes = Feature(operation: .drill(slab.id, grid)), panel = try open([slab, holes])
    let picked = try number(edge: true, [62, 22, 10], [68, 28, 10], of: Kernel.bodies(panel)[0])
    let edged = try open(panel.features + [Feature(operation: .detail(holes.id, Detail(kind: .chamfer, face: 0, edge: picked), 1), name: "Borde")])
    var ring = grid
    ring.layout = .ring
    ring.columns = 4
    try stops("Borde") { try replace(holes, with: .drill(slab.id, ring), in: edged) }
    grid.countersink = 8
    try stops("Borde") { try replace(holes, with: .drill(slab.id, grid), in: edged) } // that rim is now a cone
}

private func checkReplacedSolids() throws {
    // Another solid in the same step does not hand its roles over.
    let solid = Feature(operation: .box(20, 20, 20)), press = Feature(operation: .press(solid.id, 1, 5), name: "Cara")
    let project = try open([solid, press])
    try expect(abs(box(project).volume - 10_000) < 0.01)
    try expect(abs(box(replace(solid, with: .box(20, 30, 20), in: project)).volume - 15_000) < 0.01)
    for other in [Operation.cylinder(10, 20), .gear(SpurGear()), .bearing(Bearing())] { try stops("Cara") { try replace(solid, with: other, in: project) } }
    // The right side of a rectangle is not the wall of a circle, but the top is still the top.
    let sketch = Feature(operation: .sketch(.xy, false, 0, 0, 30, 20)), block = Feature(operation: .extrude(sketch.id, 10))
    let base = try open([sketch, block]), body = try Kernel.bodies(base)[0]
    for (low, high, name) in [([30, 0, 0], [30, 20, 10], "Lado"), ([0, 0, 10], [30, 20, 10], "Tapa")] as [(SIMD3<Float>, SIMD3<Float>, String)] {
        let pressed = try open(base.features + [Feature(operation: .press(block.id, number(low, high, of: body), 5), name: name)])
        let circle = Operation.sketch(.xy, true, 0, 0, 10, 0)
        if name == "Tapa" { try expect(abs(box(replace(sketch, with: circle, in: pressed)).high.z - 15) < 0.01) }
        else { try stops(name) { try replace(sketch, with: circle, in: pressed) } }
    }
}

private func checkTurnedDrillings() throws {
    let block = Feature(operation: .box(60, 60, 60))
    for (plane, axis) in [(Plane.xy, RotationAxis.z), (.xz, .y), (.yz, .x)] {
        for turns in [[90], [180], [270], [-90], [90, 180], [270, 270], [450]] as [[Double]] {
            // A block, a copy turned as many times as listed, and holes in the last one.
            var features = [block], last = block.id
            for (i, degrees) in turns.enumerated() {
                let copy = Feature(operation: .transform(last, Placement(x: Double(100 * (i + 1)), axis: axis, degrees: degrees, copy: true)))
                features.append(copy)
                last = copy.id
            }
            let body = try Kernel.bodies(Project(features: features)).first { $0.id == last }!
            let middle = (body.minimum + body.maximum) / 2, center = plane == .xy ? [middle.x, middle.y] : plane == .xz ? [middle.x, middle.z] : SIMD2(middle.y, middle.z)
            let drilling = Drilling(plane: plane, u: Double(center.x), v: Double(center.y), diameter: 4, columns: 3, rows: 2, pitchU: 12, pitchV: 16)
            let holes = Feature(operation: .drill(last, drilling))
            features = try open(features + [holes]).features
            let drilled = try Kernel.bodies(Project(features: features)).first { $0.id == holes.id }!
            // The rim of the hole in the first row and the last column, on the far face.
            let u: SIMD3<Float> = plane == .yz ? [0, 1, 0] : [1, 0, 0], v: SIMD3<Float> = plane == .xy ? [0, 1, 0] : [0, 0, 1], w = SIMD3<Float>(1, 1, 1) - u - v
            let spot = middle + 12 * u - 8 * v + 30 * w
            let rim = try number(edge: true, spot - 2 * u - 2 * v, spot + 2 * u + 2 * v, of: drilled)
            let edge = Feature(operation: .detail(holes.id, Detail(kind: .chamfer, face: 0, edge: rim), 1), name: "Borde")
            let project = try open(features + [edge])
            let linked = try propose(#"[{"type":"update_copies","target":"\#(holes.id)"}]"#, on: project)
            func bevel(_ project: Project) throws -> SIMD3<Float>? {
                let wide = try circles(6, in: Kernel.bodies(project).first { near(($0.minimum + $0.maximum) / 2, middle) }!)
                return wide.count == 1 ? wide[0] : nil
            }
            let what = "\(plane) \(turns)"
            try expect(bevel(project).map { near($0, spot) } == true, what)
            try expect(bevel(linked).map { near($0, spot) } == true, what)
            // One more of what now runs across: the rim keeps its distance to the corner where the rows began.
            let i = linked.features.firstIndex { $0.id == holes.id }!
            guard case .drill(let target, var pattern) = linked.features[i].operation else { preconditionFailure("Not a pattern") }
            let odd = Int(turns.reduce(0, +) / 90) % 2 != 0
            if odd { pattern.rows += 1 } else { pattern.columns += 1 }
            let wider = try replace(holes, with: .drill(target, pattern), in: linked)
            try expect(bevel(wider).map { near($0, spot - 6 * u) } == true, what)
        }
    }
    let grid = Drilling(columns: 1, rows: 64), row = Drilling(columns: 64, rows: 1), ring = Drilling(layout: .ring, columns: 64)
    for quarters in 0..<4 {
        for var pattern in [grid, row, ring, Drilling(columns: 8, rows: 8)] {
            pattern.quarters = quarters
            try expect(Set((0..<64).map(pattern.index)).count == 64)
            try expect((0..<64).allSatisfy { (pattern.index($0) >= 4096) == (pattern.layout == .ring) })
        }
    }
}

private func checkFormedParts() throws {
    // A second bend goes in before the free end, which goes on being the end.
    let sheet = Feature(operation: .bend(SheetBend())), body = try Kernel.bodies(Project(features: [sheet]))[0]
    let end = try number([body.maximum.x - 2, body.maximum.y, 0], [body.maximum.x, body.maximum.y, 30], of: body)
    let project = try open([sheet, Feature(operation: .press(sheet.id, end, 5), name: "Punta")])
    try expect(abs(box(project).high.y - body.maximum.y - 5) < 0.01)
    var bend = SheetBend()
    bend.second = SheetFold(length: 15, degrees: 90, radius: 3, k: 0.4, down: true)
    let plain = try Kernel.bodies(Project(features: [Feature(operation: .bend(bend))]))[0], longer = try box(replace(sheet, with: .bend(bend), in: project))
    try expect(abs(longer.high.x - plain.maximum.x - 5) < 0.01 && abs(longer.volume - plain.volume - 5 * 2 * 30) < 0.01, "\(longer) \(plain.maximum)")

    // The head of a bolt can be followed when the bolt gets longer. Its thread cannot, and says so.
    let bolt = Feature(operation: .hardware(.bolt, .m6, 12)), shape = try Kernel.bodies(Project(features: [bolt]))[0]
    let top = try number([shape.minimum.x, shape.minimum.y, -4], [shape.maximum.x, shape.maximum.y, -4], of: shape)
    let low = shape.vertices.filter { $0.z > 11.9 }.map(\.face), tip = Dictionary(grouping: shape.vertices, by: \.face).first { low.contains($0.key) && $0.value.allSatisfy { $0.z > 11.99 } }!.key + 1
    let head = try open([bolt, Feature(operation: .press(bolt.id, top, 1), name: "Cabeza")])
    let long = try box(replace(bolt, with: .hardware(.bolt, .m6, 20), in: head))
    try expect(abs(long.low.z + 5) < 0.01 && abs(long.high.z - 20) < 0.01, "\(long)")
    let point = try open([bolt, Feature(operation: .press(bolt.id, tip, 1), name: "Punta")])
    try stops("Punta") { try replace(bolt, with: .hardware(.bolt, .m6, 20), in: point) }
    // Everything the engine makes has names. References to faces and edges depend on it.
    let oval = Feature(operation: .ellipse(.xy, 0, 0, 15, 8))
    var projects = Fastener.allCases.map { Project(features: [Feature(operation: .hardware($0, .m6, 12))]) }
    projects += [Project(features: [oval, Feature(operation: .twoSided(oval.id, 10, 5))])]
    for file in try FileManager.default.contentsOfDirectory(atPath: "tests/referencias").map({ "tests/referencias/" + $0 }) + ["examples/Transmision.otriform"] {
        projects.append(try JSONDecoder().decode(Project.self, from: Data(contentsOf: URL(fileURLWithPath: file))))
    }
    for project in projects {
        let pin = try Kernel.pinning(project)
        for body in try Kernel.bodies(project) {
            for face in Set(body.vertices.map(\.face)) { try expect(pin(.press(body.id, face + 1, 1)).selection?.isPinned == true) }
            for edge in Set(body.outlines.map(\.face)) { try expect(pin(.detail(body.id, Detail(kind: .fillet, face: 0, edge: edge), 1)).selection?.isPinned == true) }
        }
    }
}

/// Both rims of a hole across a cylinder have the same names, and after some turns also the same rows with the rims swapped.
private func checkTurnedTwins() throws {
    let cylinder = Feature(operation: .cylinder(10, 20)), block = Feature(operation: .box(40, 60, 60)), slab = Feature(operation: .box(60, 40, 60))
    func cut(_ tool: Feature, _ x: Double, _ y: Double) -> [Feature] {
        let place = Feature(operation: .transform(tool.id, Placement(x: x, y: y, z: -20)))
        return [cylinder, tool, place, Feature(operation: .cut(cylinder.id, place.id))]
    }
    let across = (Plane.yz, 0.0, 10.0)
    for (steps, axis, before, after, (plane, u, v)) in [
        (cut(block, 0, -30), .z, 72, 252, across), ([cylinder], .x, 90, 270, (.xy, 0, 0.5)),
        (cut(slab, -30, 1), .x, 0, 180, across), (cut(slab, -30, 1), .z, 0, 180, across)
    ] as [([Feature], RotationAxis, Double, Double, (Plane, Double, Double))] {
        let what = "\(axis) \(after)"
        let turn = Feature(operation: .transform(steps.last!.id, Placement(axis: axis, degrees: before)))
        let hole = Feature(operation: .hole(turn.id, plane, u, v, 3))
        let base = try open(steps + [turn, hole])
        /// Center of the edge a project works on in its last step, by the number the engine received.
        func place(_ project: Project) throws -> SIMD3<Float> {
            let body = try Kernel.bodies(Project(features: Array(project.features.dropLast())))[0]
            let edge = bounds(body.outlines)[project.features.last!.operation.selection!.edge]!
            return (edge.low + edge.high) / 2
        }
        // The fillet can be on the pierced body itself or on one that was turned and moved afterwards.
        let last = Feature(operation: .transform(hole.id, Placement(x: 5, axis: .y, degrees: 30)))
        for features in [base.features, base.features + [last]] {
            let shown = Project(features: features), target = features.last!.id, pin = try Kernel.pinning(shown), whole = try Kernel.bodies(shown)[0]
            let twins = try Set(whole.outlines.map(\.face)).sorted().filter {
                try pin(.detail(target, Detail(kind: .fillet, face: 0, edge: $0), 0.3)).selection!.edgeReference!.twin != nil
            }
            try expect(twins.count >= 2, what)
            var filleted = 0
            for edge in twins {
                let fillet = Feature(operation: .detail(target, Detail(kind: .fillet, face: 0, edge: edge), 0.3), name: "Borde")
                guard let project = try? open(features + [fillet]) else { continue }
                filleted += 1
                try stops("Borde") { try replace(turn, with: .transform(steps.last!.id, Placement(axis: axis, degrees: after)), in: project) }
                // Sizes, positions and turning the finished piece are followed, unless the engine swaps both rims. It does so
                // with the lying cylinder and when the hole leaves the middle, and only the ends of the seam show it.
                let old = try place(project)
                for (step, operation) in [(cylinder, .cylinder(10, 20.5)), (hole, .hole(turn.id, plane, u, v, 3.2)),
                                          (turn, .transform(steps.last!.id, Placement(x: 0.2, y: 0.2, axis: axis, degrees: before)))] as [(Feature, Operation)] {
                    let changed: Project
                    do { changed = try replace(step, with: operation, in: project) } catch {
                        try expect(error.localizedDescription.contains("Borde · No se puede saber"), error.localizedDescription)
                        try expect(before == 90 || step.id == turn.id, "\(what), \(edge), \(step.kind): \(error.localizedDescription)")
                        continue
                    }
                    let new = try place(changed)
                    try expect(length(new - old) < 1.5, "\(what), \(edge), \(step.kind): \(old) \(new)")
                }
                if features.count > base.features.count {
                    let moved = try replace(last, with: .transform(hole.id, Placement(x: 5)), in: project)
                    try expect(moved.features.last!.operation.selection?.edge == edge, what)
                }
            }
            try expect(filleted >= 2, "\(what): \(filleted) of \(twins.count)")
        }
    }
}

/// Fifteen unions of a body with itself give each face too many names, so nothing on it can be followed.
private func checkLoneNumbers() throws {
    let block = Feature(operation: .box(20, 20, 20)), hole = Feature(operation: .hole(block.id, .xy, 10, 10, 4))
    var features = [block, hole], last = hole.id
    for _ in 0..<15 {
        let copy = Feature(operation: .transform(last, Placement(copy: true))), union = Feature(operation: .fuse(last, copy.id))
        features += [copy, union]
        last = union.id
    }
    let fillet = Feature(operation: .detail(last, Detail(kind: .fillet, face: 0, edge: 1), 1), name: "Redondeado")
    let project = try open(features + [fillet])
    try expect(project.features.last!.operation.selection?.isPinned == false)
    // It opens, and what does not reach it can change.
    let other = Feature(operation: .box(5, 5, 5))
    var next = project
    next.features.append(other)
    try expect(Kernel.regenerate(next, from: project).bodies.count == 2)
    next.features[next.features.firstIndex { $0.id == fillet.id }!].operation = .detail(last, Detail(kind: .fillet, face: 0, edge: 1), 2)
    _ = try Kernel.regenerate(next, from: project)
    try stops("Redondeado") { try replace(block, with: .box(30, 20, 20), in: project) }
    try stops("Redondeado") { try propose(#"[{"type":"remove_feature","featureId":"\#(hole.id)"}]"#, on: project) }
    // In a proposal the number is of the body shown, so it cannot wait until the others are applied.
    try stops("arista 2") {
        try propose(#"[{"type":"rename","featureId":"\#(block.id)","name":"A"},{"type":"chamfer","target":"\#(last)","edgeNumber":2,"distanceMm":1}]"#,
                    on: Project(features: Array(project.features.dropLast())))
    }
}

@MainActor
private func checkSharedContext() async throws {
    let store = Workspace()
    func settle() async throws { while store.busy { try await Task.sleep(for: .milliseconds(1)) } }
    store.open(from: URL(fileURLWithPath: "tests/referencias/bolsillo-redondeo.otriform"))
    try await settle()
    try expect(store.issue == nil && !store.dirty && store.project.schemaVersion == 7)
    let step = store.project.features.last!, reference = step.operation.selection!.edgeReference!
    let context = store.chatContext
    try expect(!context.contains("eference") && !context.contains(reference.sides[0].first!.key + "\"") && !context.contains("neighbors"))
    try expect(step.agentView.parameters["edgeNumber"] == 15)

    // The number follows the edge, and is not announced as a change of that step.
    let place = store.project.features[2]
    let json = #"[{"type":"transform","target":"\#(store.project.features[1].id)","resultRef":"\#(place.id)","dxMm":20,"dyMm":-5,"dzMm":5,"axis":"Z","degrees":0,"copy":false}]"#
    let proposal = try await store.proposeChat(JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8)), from: store.chatSnapshot)
    try expect(proposal.changes.count == 1 && proposal.changes[0].hasPrefix("Posición"), "\(proposal.changes)")
    store.resolveChat(proposal.plan.id, approve: true)
    let moved = store.project.features.last!
    try expect(moved.agentView.parameters["edgeNumber"] == 18 && moved.operation.selection?.edgeReference == reference)
    store.moveHistory(back: true)
    try await settle()
    try expect(store.project.features.last!.operation == step.operation)

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    store.save(to: file)
    try await settle()
    var saved = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file))
    try expect(saved.schemaVersion == Project.currentVersion && saved.features.last!.operation == step.operation)
    // A document of a later version is refused, as version 7 does with this one.
    saved.schemaVersion = Project.currentVersion + 1
    try stops("Versión") { try Kernel.regenerate(saved) }
}
