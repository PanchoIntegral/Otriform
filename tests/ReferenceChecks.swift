import Foundation
import OtriformEngine
import simd

/// Volume and centroid worked out by hand, without the engine.
private struct Solid {
    var volume = 0.0
    // Not a SIMD3: Swift 6.4 can give an async function that keeps one across an await a frame a few bytes short,
    // and then it writes over the memory of its caller.
    private var x = 0.0, y = 0.0, z = 0.0
    var moment: SIMD3<Double> {
        get { [x, y, z] }
        set { (x, y, z) = (newValue.x, newValue.y, newValue.z) }
    }
    var centroid: SIMD3<Double> { moment / volume }

    static func + (a: Solid, b: Solid) -> Solid { Solid(volume: a.volume + b.volume, moment: a.moment + b.moment) }
    static func - (a: Solid, b: Solid) -> Solid { Solid(volume: a.volume - b.volume, moment: a.moment - b.moment) }

    init(volume: Double, moment: SIMD3<Double>) { (self.volume, x, y, z) = (volume, moment.x, moment.y, moment.z) }
    init(_ volume: Double, at center: SIMD3<Double>) { self.init(volume: volume, moment: center * volume) }
    init(_ bodies: [Body]) { self = bodies.reduce(Solid(0, at: .zero)) { $0 + Solid($1.volume, at: $1.centroid) } }

    static func block(_ low: SIMD3<Double>, _ size: SIMD3<Double>) -> Solid { Solid(size.x * size.y * size.z, at: low + size / 2) }

    /// What a fillet takes from a right-angled edge. `inward` has a 1 or −1 on the two axes that cross it.
    static func fillet(_ middle: SIMD3<Double>, _ inward: SIMD3<Double>, _ r: Double, length: Double) -> Solid {
        Solid((1 - .pi / 4) * r * r * length, at: middle + inward * (r * (10 - 3 * .pi) / (12 - 3 * .pi)))
    }

    /// What a chamfer takes from the same edge.
    static func chamfer(_ middle: SIMD3<Double>, _ inward: SIMD3<Double>, _ d: Double, length: Double) -> Solid {
        Solid(d * d / 2 * length, at: middle + inward * (d / 3))
    }

    static func cylinder(_ radius: Double, _ height: Double, at center: SIMD3<Double>) -> Solid { Solid(.pi * radius * radius * height, at: center) }

    /// What a chamfer takes from the rim of a hole that opens at `top`, looking up.
    static func rim(_ top: SIMD3<Double>, _ r: Double, _ d: Double) -> Solid {
        let volume = .pi * (r * d * d + d * d * d / 3), depth = .pi * (r * d * d * d / 3 + d * d * d * d / 12)
        return Solid(volume: volume, moment: top * volume - [0, 0, depth])
    }

    /// What a round hole takes from a cylinder it crosses at right angles through the axis.
    static func crossing(_ r: Double, _ radius: Double, at center: SIMD3<Double>) -> Solid {
        let n = 2000 // Simpson
        let sum = (0...n).reduce(0.0) { sum, i in
            let a = .pi / 2 * Double(i) / Double(n), x = r * sin(a)
            return sum + (i == 0 || i == n ? 1 : i % 2 == 1 ? 4 : 2) * pow(r * cos(a), 2) * (radius * radius - x * x).squareRoot()
        }
        return Solid(8 * sum * .pi / 2 / Double(n) / 3, at: center)
    }

    /// A round bar along a path of straight sides that meet at right angles, on XZ.
    static func bar(_ path: [SIMD3<Double>], _ r: Double) -> Solid {
        var solid = Solid(0, at: .zero)
        for (a, b) in zip(path, path.dropFirst()) { solid = solid + Solid(.pi * r * r * length(b - a), at: (a + b) / 2) }
        // The miter takes from the inside of each corner what it adds outside.
        for i in 1..<(path.count - 1) {
            solid.moment += (normalize(path[i] - path[i-1]) - normalize(path[i+1] - path[i])) * (1.5 * .pi * pow(r, 4) / 4)
        }
        return solid
    }

    /// Involute teeth of 20°, area by Green's theorem.
    static func gear(_ gear: SpurGear, height: Double) -> Solid {
        let pitch = gear.pitchDiameter / 2, base = pitch * cos(.pi / 9), root = pitch - 1.25 * gear.module, tip = pitch + gear.module
        func parameter(_ r: Double) -> Double { max(0, r * r / (base * base) - 1).squareRoot() }
        let step = 2 * .pi / Double(gear.teeth), half = step / 4 + tan(.pi / 9) - .pi / 9, t0 = parameter(root), t1 = parameter(tip)
        func angle(_ t: Double) -> Double { half - t + atan(t) }
        let tooth = base * base * (pow(t1, 3) - pow(t0, 3)) / 3 + tip * tip * angle(t1) + root * root * (step / 2 - angle(t0))
        return Solid((Double(gear.teeth) * tooth - .pi * gear.bore * gear.bore / 4) * height, at: [0, 0, height / 2])
    }

    /// Two races with a round groove, and the balls.
    static func bearing(_ bearing: Bearing) -> Double {
        let track = (bearing.bore + bearing.outer) / 4, r = bearing.ball / 2, gap = 0.72 * r, groove = 1.04 * r
        let ring = pow(track - gap, 2) - pow(bearing.bore / 2, 2) + pow(bearing.outer / 2, 2) - pow(track + gap, 2)
        let segment = groove * groove * acos(gap / groove) - gap * (groove * groove - gap * gap).squareRoot()
        return .pi * bearing.width * ring - 4 * .pi * track * segment + Double(bearing.count) * 4 / 3 * .pi * pow(r, 3)
    }

    func moved(_ shift: SIMD3<Double>) -> Solid { Solid(volume, at: centroid + shift) }

    /// Turned 90° around the vertical through `center`, and then moved.
    func turned(_ center: SIMD3<Double>, _ shift: SIMD3<Double>) -> Solid {
        let arm = centroid - center
        return Solid(volume, at: center + shift + [-arm.y, arm.x, arm.z])
    }

    /// Together with a copy at X 100 and its reflection on X −20, like «copias».
    var tripled: Solid { Solid(volume: 3 * volume, moment: moment * [1, 3, 3] + [60 * volume, 0, 0]) }
}

private enum Outcome {
    case solid(Solid)
    /// Only the volume, where the centroid adds nothing.
    case volume(Double)
    /// The step stops with this cause, and with it only the steps that depend on it. The rest gives this solid.
    case stops(StepStop.Cause, Solid, repair: Repair?)
    /// Nothing changes, with an error that names the step.
    case rejected
    /// The step takes something from this solid, around this point. For fillets on curved edges, which have no simple volume.
    case removes(Solid, near: SIMD3<Double>)
    /// Stopping is also safe here: the names do not say which one it was.
    case removesOrStop(Solid, near: SIMD3<Double>)
}

/// The same step on the face or edge with this middle.
private struct Repair {
    let point: SIMD3<Double>, solid: Solid
    init(near point: SIMD3<Double>, gives solid: Solid) { (self.point, self.solid) = (point, solid) }
}

private extension Body {
    /// Number of the edge whose bounds, or of the face whose area, have the closest middle.
    func number(near point: SIMD3<Double>, edge: Bool) -> UInt32 {
        var middles: [UInt32: SIMD3<Double>] = [:]
        func p(_ v: FXVertex) -> SIMD3<Double> { [Double(v.x), Double(v.y), Double(v.z)] }
        if edge {
            for (i, points) in Dictionary(grouping: outlines, by: \.face) {
                middles[i] = (points.map(p).reduce(p(points[0]), simd_min) + points.map(p).reduce(p(points[0]), simd_max)) / 2
            }
        } else {
            var area: [UInt32: Double] = [:]
            for i in stride(from: 0, to: vertices.count, by: 3) {
                let (a, b, c) = (p(vertices[i]), p(vertices[i + 1]), p(vertices[i + 2])), size = length(cross(b - a, c - a)), face = vertices[i].face + 1
                area[face, default: 0] += size
                middles[face, default: .zero] += (a + b + c) / 3 * size
            }
            for (face, size) in area { middles[face]! /= size }
        }
        return middles.min { length($0.value - point) < length($1.value - point) }!.key
    }
}

private enum Change {
    case feature(Feature)
    /// A proposal of the assistant, which is the only way to remove a step.
    case operations([AgentOperation])
}

private typealias Edit = (Project) -> Change

private struct Case {
    let document: String, edit: String
    /// The step that holds the reference.
    let step: String
    let edits: [Edit]
    let expected: Outcome

    init(_ document: String, _ edit: String, _ step: String, _ edits: Edit..., gives expected: Outcome) {
        (self.document, self.edit, self.step, self.edits, self.expected) = (document, edit, step, edits, expected)
    }
}

private func change(_ step: String, _ body: @escaping (inout Operation) -> Void) -> Edit {
    { project in
        var feature = project.features.first { $0.title == step }!
        body(&feature.operation)
        return .feature(feature)
    }
}

private func set(_ step: String, _ operation: Operation) -> Edit { change(step) { $0 = operation } }

private func place(_ x: Double, _ y: Double, _ z: Double, _ step: String = "Posición") -> Edit {
    change(step) { operation in
        guard case .transform(let id, _) = operation else { fatalError("Not a placement") }
        operation = .transform(id, Placement(x: x, y: y, z: z))
    }
}

private func profile(_ step: String = "Perfil", _ body: @escaping (inout PolygonSketch) throws -> Void) -> Edit {
    change(step) { operation in
        guard case .polygon(var sketch) = operation else { fatalError("Not a profile") }
        try! body(&sketch)
        operation = .polygon(sketch)
    }
}

private func drill(_ plane: Plane, _ u: Double, _ v: Double) -> Edit {
    change("Taladro") { operation in
        guard case .hole(let id, _, _, _, let diameter) = operation else { fatalError("Not a hole") }
        operation = .hole(id, plane, u, v, diameter)
    }
}

private func repeated(_ count: Int) -> Edit {
    change("Tacos") { operation in
        guard case .pattern(let base, let tool, var pattern) = operation else { fatalError("Not a pattern") }
        pattern.count = count
        operation = .pattern(base, tool, pattern)
    }
}

/// A new step on the named one, with numbers of the current revision.
private func add(_ name: String, on step: String, _ operation: @escaping (UUID) -> Operation) -> Edit {
    { project in .feature(Feature(operation: operation(project.features.first { $0.name == step }!.id), name: name)) }
}

/// A new step on the edge of the named one with this middle.
private func add(_ name: String, on step: String, near point: SIMD3<Double>, _ kind: DetailKind, _ size: Double) -> Edit {
    { project in
        let base = project.features.first { $0.title == step }!, body = try! Kernel.bodies(project).first { $0.id == base.id }!
        return .feature(Feature(operation: .detail(base.id, Detail(kind: kind, face: 0, edge: body.number(near: point, edge: true)), size), name: name))
    }
}

/// Words that start with @ stand for the step of that name.
private func propose(_ operations: [String: Any]...) -> Edit {
    { project in
        .operations(operations.map { operation in
            let values = operation.mapValues { value -> Any in
                guard let name = value as? String, name.hasPrefix("@") else { return value }
                return project.features.first { "@" + $0.title == name }!.id.uuidString
            }
            return try! JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: values))
        })
    }
}

private func remove(_ step: String) -> Edit { propose(["type": "remove_feature", "featureId": "@" + step]) }

private func drilling(_ step: String = "Taladros", _ body: @escaping (inout Drilling) -> Void) -> Edit {
    change(step) { operation in
        guard case .drill(let id, var pattern) = operation else { fatalError("Not a pattern of holes") }
        body(&pattern)
        operation = .drill(id, pattern)
    }
}

/// The way the editor removes a point.
private func removePoint(_ i: Int) -> Edit {
    profile {
        $0.vertices.remove(at: i)
        $0.repairReferences(afterRemoving: i)
    }
}

private func insertPoint(_ i: Int, _ point: SIMD2<Double>, in step: String = "Perfil") -> Edit {
    profile(step) { $0.vertices.insert(SketchVertex(position: point), at: i) }
}

/// Every document in tests/referencias, written by version 7, and its volume there. «version-1» only has what the first version saved.
private let documents: [String: Double] = [
    "bolsillo-redondeo": 23000 - (4 - .pi) * 10,
    "bolsillo-chaflan": 23000 - 20,
    "saliente-chaflan": 26000 - 20,
    "bolsillo-contorno": 23000 - (50 - 4 / 3.0),
    "prolongada-vaciado": 36000 - (56 * 36 + 32 * 36) * 6,
    "perfil-vaciado": 24000 - 56 * 36 * 8,
    "perfil-tapa": 36000,
    "perfil-lado": 27000,
    "prolongada-extrusion": 40500,
    "agujero-extrusion": 27000 - 160 * .pi,
    "bolsillo-relieve": 23000 + 120,
    "saliente-corte": 26000 - 300,
    "bolsillo-pared": 23000 - 300,
    "bolsillo-pared-boceto": 23000 - 24,
    "muesca-extrusion": 20500 + 1700 * 2,
    "muesca-redondeo": 20500 - (4 - .pi) * 60,
    "muesca-boceto": 20500 - 60,
    "muesca-vaciado": 5284 - (1 - .pi / 4) * 98 - 2 * (1 - .pi / 6), // the walls go round the edges of the notch
    "ranura-extrusion": 20000 + 800 * 2,
    "ranura-redondeo": 20000 - (4 - .pi) * 20,
    "cilindro-chaflan": 24000 - 250 * .pi - 16 * .pi / 3,
    "importada-redondeo": 23000 - (4 - .pi) * 10,
    "copias": 3 * 23000,
    "copias-redondeo": 3 * (23000 - (4 - .pi) * 10),
    "propia-copia": 46000 - (4 - .pi) * 10,
    "patron-redondeo": 20750 - (1 - .pi / 4) * 10,
    "perfil-punto": 30000,
    "perfil-huecos": 24000 - 500 * .pi - 16 * .pi / 3,
    "taladros-rejilla": 60000 - 540 * .pi - 10 * .pi / 3,
    "taladros-circulo": 60000 - 360 * .pi - 10 * .pi / 3,
    "taladros-girados": 120000 - 540 * .pi - 10 * .pi / 3,
    "revolucion-extrusion": 10500 * .pi,
    "transicion-redondeo": 48000 - (4 - .pi) * 30,
    "transicion-extrusion": 30000,
    "barrido-extrusion": 1875 * .pi,
    "engranaje-extrusion": Solid.gear(SpurGear(), height: 10).volume,
    "engranaje-chaflan": Solid.gear(SpurGear(), height: 8).volume - 10 * .pi / 3,
    "taladro-esquina": 24000 - 10 * (16 * .pi - 16 * acos(0.5) + 2 * 12.0.squareRoot()) - (4 - .pi) * 10,
    "taladro-borde": 24000 - 250 * .pi - 16 * .pi / 3,
    "version-1": 23000 - (4 - .pi) * 10,
    // The volume of a fillet on a curved edge is the one of version 7.
    "gemelas-redondeo": 46855.584613,
    "gemelas-giro": 47138.325544,
    "cilindro-tumbado": (.cylinder(10, 20, at: .zero) - .crossing(1.5, 10, at: .zero) as Solid).volume,
    "cadena": 2 * (23000 - (4 - .pi) * 10 - 40 * .pi - 250) + 1000 - (1 - .pi / 4) * 10,
]

// To add a case: save the document in tests/referencias, write its volume above and its edit here.
private func cases() -> [Case] {
    let plate = Solid.block(.zero, [60, 40, 10])
    let whole = plate - .block([20, 15, 5], [20, 10, 5])
    let open = plate - .block([20, 0, 5], [20, 5, 5]), side = plate - .block([0, 15, 5], [15, 10, 5])
    let corner = Solid.fillet([60, 40, 5], [-1, -1, 0], 2, length: 10)
    let bevel = Solid.chamfer([60, 40, 5], [-1, -1, 0], 2, length: 10)
    // The profile without its triangular corner of 5 mm.
    func trimmed(_ x: Double, _ y: Double, height: Double) -> Solid {
        .block(.zero, [60, 40, height]) - .chamfer([x, y, height / 2], [x == 0 ? 1 : -1, y == 0 ? 1 : -1, 0], 5, length: height)
    }
    let leg = 1 + 2 * 2.0.squareRoot() // of that corner, 2 mm further in
    let hollow = Solid.block([2, 2, 2], [56, 36, 8]) - .chamfer([58, 38, 6], [-1, -1, 0], leg, length: 8)
    let studs = (0..<4).map { Solid.block([5 + 15 * Double($0), 5, 10], [5, 5, 10]) }
    let board = Solid.block(.zero, [100, 20, 10])
    let notched = plate - .block([50, 35, 0], [10, 5, 10]), back = plate - .block([20, 35, 5], [20, 5, 5])
    let split = plate - .block([20, 0, 5], [20, 40, 5]), rest = plate - .block([0, 0, 5], [15, 40, 5])
    let blind = plate - .cylinder(5, 5, at: [30, 20, 7.5])
    let triangle = Solid(12000, at: [20, 40 / 3.0, 5]) + Solid(3000, at: [30, -10 / 3.0, 5])
    let fillet = add("Esquina", on: "Copia") { .detail($0, Detail(kind: .fillet, face: 0, edge: 15), 2) }
    let press = add("Estirado", on: "Copia") { .press($0, 4, 2) }
    let wall = add("Pared movida", on: "Copia") { .press($0, 9, -3) }
    let hole = add("Taladro", on: "Esquina") { .hole($0, .xy, 10, 32, 4) }
    let bore = Solid(40 * .pi, at: [10, 32, 5])
    let cross = Solid.crossing(5, 20, at: [0, 0, 20]), front: SIMD3<Double> = [0, 19.4, 20]
    let left = Solid.cylinder(5, 10, at: [15, 20, 5]), right = Solid.cylinder(5, 10, at: [45, 20, 5]), third = Solid.cylinder(3, 10, at: [30, 20, 5])
    let panel = Solid.block(.zero, [100, 60, 10])
    func holes(_ count: Double) -> Solid { Solid(count * 90 * .pi, at: [50, 30, 5]) }
    let blade = Solid.block([0, 0, -5], [5, 5, 30]), apart = Solid.block([200, 0, 0], [10, 10, 10]) - .fillet([210, 10, 5], [-1, -1, 0], 1, length: 10)
    let finished = notched - .fillet([60, 0, 5], [-1, 1, 0], 2, length: 10) - bore - .block(.zero, [5, 5, 10])
    let wide = panel - holes(8) - .rim([42.5, 40, 10], 3, 1)
    let turn = add("Copia", on: "Borde") { .transform($0, Placement(x: 200, degrees: 90, copy: true)) }

    return [
        // Fillet, chamfer and contour.
        Case("bolsillo-redondeo", "bolsillo a Y −5", "Esquina", place(20, -5, 5), gives: .solid(open - corner)),
        Case("bolsillo-redondeo", "agujero nuevo y bolsillo a Y −5", "Esquina", hole, place(20, -5, 5), gives: .solid(open - corner - bore)),
        Case("bolsillo-redondeo", "bolsillo que acorta la esquina", "Esquina", place(50, 35, 5),
             gives: .solid(plate - .block([50, 35, 5], [10, 5, 5]) - .fillet([60, 40, 2.5], [-1, -1, 0], 2, length: 5))),
        Case("bolsillo-redondeo", "bolsillo que se lleva la esquina", "Esquina", place(50, 35, -5), 
             gives: .stops(.lost, notched, repair: .init(near: [60, 0, 5], gives: notched - .fillet([60, 0, 5], [-1, 1, 0], 2, length: 10)))),
        Case("bolsillo-redondeo", "placa de 80 mm", "Esquina", set("Placa", .box(80, 40, 10)),
             gives: .solid(.block(.zero, [80, 40, 10]) - .block([20, 15, 5], [20, 10, 5]) - .fillet([80, 40, 5], [-1, -1, 0], 2, length: 10))),
        Case("bolsillo-redondeo", "agujero nuevo en otra zona", "Esquina", hole,
             gives: .solid(whole - corner - bore)),
        Case("bolsillo-chaflan", "bolsillo a Y −5", "Esquina", place(20, -5, 5), gives: .solid(open - bevel)),
        Case("bolsillo-chaflan", "bolsillo que se lleva la esquina", "Esquina", place(50, 35, -5), 
             gives: .stops(.lost, notched, repair: .init(near: [60, 0, 5], gives: notched - .chamfer([60, 0, 5], [-1, 1, 0], 2, length: 10)))),
        Case("importada-redondeo", "bolsillo a Y −5", "Esquina", place(20, -5, 5), gives: .solid(open - corner)),
        Case("saliente-chaflan", "saliente a X 40", "Esquina", place(40, 15, 10),
             gives: .solid(plate + .block([40, 15, 10], [20, 10, 10]) - bevel)),
        Case("bolsillo-contorno", "bolsillo a X −5", "Contorno", place(-5, 15, 5), gives: .volume(23250 - (50 - 4 / 3.0))),
        Case("cilindro-chaflan", "taladro ciego", "Borde inferior", place(30, 20, 5), 
             gives: .stops(.lost, blind, repair: .init(near: [30, 20, 10], gives: blind - .rim([30, 20, 10], 5, 1)))),

        // Shell.
        Case("prolongada-vaciado", "prolongación de 20 mm", "Vaciado lateral", set("Herramienta", .box(30, 20, 10)),
             gives: .solid(plate + .block([60, 0, 0], [30, 20, 10]) - .block([2, 2, 2], [56, 36, 6]) - .block([58, 2, 2], [32, 16, 6])
                           - .fillet([58, 18, 5], [1, 1, 0], 2, length: 6))), // the wall goes round the inner corner
        Case("prolongada-vaciado", "prolongación dentro de la placa", "Vaciado lateral", place(20, 0, 0), 
             gives: .stops(.lost, plate, repair: .init(near: [60, 20, 5], gives: plate - .block([2, 2, 2], [58, 36, 6])))),
        Case("muesca-vaciado", "muesca que parte la cara en dos", "Vaciado superior", place(20, -5, 5), 
             gives: .stops(.ambiguous, split, repair: nil)),
        Case("perfil-vaciado", "esquina del perfil recortada", "Vaciado superior", profile { try $0.trimCorner(2, distance: 5) },
             gives: .solid(trimmed(60, 40, height: 10) - hollow)),

        // Pressed face.
        Case("perfil-tapa", "esquina del perfil recortada", "Estirado", profile { try $0.trimCorner(2, distance: 5) },
             gives: .solid(trimmed(60, 40, height: 15))),
        Case("perfil-tapa", "hueco en el perfil", "Estirado", profile { $0.openings = [[30, 20, 5]] },
             gives: .solid(.block(.zero, [60, 40, 15]) - Solid(375 * .pi, at: [30, 20, 7.5]))),
        Case("perfil-tapa", "perfil en el plano XZ", "Estirado", profile { $0.plane = .xz }, gives: .solid(.block(.zero, [60, 15, 40]))),
        Case("perfil-lado", "otra esquina del perfil recortada", "Estirado", profile { try $0.trimCorner(0, distance: 5) },
             gives: .solid(trimmed(0, 0, height: 10) + .block([0, 40, 0], [60, 5, 10]))),
        Case("prolongada-extrusion", "prolongación de 15 mm de alto", "Estirado", set("Herramienta", .box(30, 40, 15)),
             gives: .solid(.block(.zero, [60, 45, 10]) + .block([60, 0, 0], [30, 45, 15]))),
        Case("agujero-extrusion", "taladro en el plano YZ", "Estirado", drill(.yz, 20, 5),
             gives: .solid(.block(.zero, [60, 45, 10]) - Solid(960 * .pi, at: [30, 20, 5]))),
        Case("bolsillo-pared", "bolsillo a Y 35, sin esa pared", "Pared movida", place(20, 35, 5), 
             gives: .stops(.lost, back, repair: .init(near: [30, 35, 7.5], gives: back - .block([20, 32, 5], [20, 3, 5])))),
        Case("bolsillo-pared", "bolsillo a Y 12", "Pared movida", place(20, 12, 5), gives: .solid(plate - .block([20, 12, 5], [20, 13, 5]))),
        Case("muesca-extrusion", "muesca que parte la cara en dos", "Estirado", place(20, -5, 5), 
             gives: .stops(.ambiguous, split, repair: .init(near: [10, 20, 10], gives: split + .block([0, 0, 10], [20, 40, 2])))),
        Case("ranura-extrusion", "ranura que deja solo la otra parte", "Estirado", place(-5, -5, 5), 
             gives: .stops(.ambiguous, rest, repair: .init(near: [37.5, 20, 10], gives: rest + .block([15, 0, 10], [45, 40, 2])))),
        Case("ranura-extrusion", "ranura a X 10", "Estirado", place(10, -5, 5),
             gives: .solid(plate - .block([10, 0, 5], [20, 40, 5]) + .block([0, 0, 10], [10, 40, 2]))),

        // Edges that split.
        Case("muesca-redondeo", "muesca que parte la arista en dos", "Canto", place(20, -5, 5), 
             gives: .stops(.ambiguous, split, repair: .init(near: [10, 0, 10], gives: split - .fillet([10, 0, 10], [0, 1, -1], 2, length: 20)))),
        Case("ranura-redondeo", "ranura que deja solo la otra parte", "Canto", place(-5, -5, 5), 
             gives: .stops(.ambiguous, rest, repair: .init(near: [37.5, 0, 10], gives: rest - .fillet([37.5, 0, 10], [0, 1, -1], 2, length: 45)))),
        Case("ranura-redondeo", "ranura a X 10", "Canto", place(10, -5, 5), 
             gives: .solid(plate - .block([10, 0, 5], [20, 40, 5]) - .fillet([5, 0, 10], [0, 1, -1], 2, length: 10))),

        // Sketch on a face.
        Case("bolsillo-relieve", "bolsillo a X −5", "Resalte", place(-5, 15, 5), gives: .solid(side + .block([25, 40, 3], [10, 3, 4]))),
        Case("saliente-corte", "saliente de lado a lado", "Cajera", set("Herramienta", .box(60, 10, 10)), place(0, 15, 10),
             gives: .solid(plate + .block([0, 15, 10], [60, 10, 10]) - .block([25, 15, 0], [10, 10, 3]))),
        Case("bolsillo-pared-boceto", "bolsillo a Y 35, sin esa pared", "Nicho", place(20, 35, 5), 
             gives: .stops(.lost, back, repair: .init(near: [30, 35, 7.5], gives: back - .block([28, 32, 6.5], [4, 3, 2])))),
        Case("bolsillo-pared-boceto", "bolsillo a Y 12", "Nicho", place(20, 12, 5),
             gives: .solid(plate - .block([20, 12, 5], [20, 10, 5]) - .block([28, 22, 6.5], [4, 3, 2]))),
        Case("muesca-boceto", "muesca que parte la cara en dos", "Marca", place(20, -5, 5), 
             gives: .stops(.ambiguous, split, repair: .init(near: [10, 20, 10], gives: split - .block([0, 19, 9], [20, 2, 1])))),

        // Repeated pieces. The new step reaches the three of them.
        Case("copias", "redondeo en una copia y bolsillo a Y −5", "Esquina", fillet, place(20, -5, 5), gives: .solid((open - corner).tripled)),
        Case("copias", "extrusión en una copia y bolsillo a X −5", "Estirado", press, place(-5, 15, 5), 
             gives: .solid((side + .block([0, 40, 0], [60, 2, 10])).tripled)),
        Case("copias", "redondeo en una copia", "Esquina", fillet, gives: .solid((whole - corner).tripled)),
        Case("copias-redondeo", "bolsillo a Y −5", "Esquina", place(20, -5, 5), gives: .solid((open - corner).tripled)),
        Case("copias-redondeo", "placa de 50 mm", "Esquina", set("Placa", .box(60, 50, 10)), 
             gives: .solid((.block(.zero, [60, 50, 10]) - .block([20, 15, 5], [20, 10, 5]) - .fillet([60, 50, 5], [-1, -1, 0], 2, length: 10)).tripled)),
        Case("propia-copia", "bolsillo a Y −5", "Esquina", place(20, -5, 5),
             gives: .solid(.block(.zero, [120, 40, 10]) - .block([20, 0, 5], [20, 5, 5]) - .block([80, 0, 5], [20, 5, 5])
                           - .fillet([120, 40, 5], [-1, -1, 0], 2, length: 10))),
        Case("propia-copia", "bolsillo a X −5", "Esquina", place(-5, 15, 5),
             gives: .solid(.block(.zero, [120, 40, 10]) - .block([0, 15, 5], [15, 10, 5]) - .block([60, 15, 5], [15, 10, 5])
                           - .fillet([120, 40, 5], [-1, -1, 0], 2, length: 10))),
        Case("propia-copia", "placa de 50 mm", "Esquina", set("Placa", .box(60, 50, 10)),
             gives: .solid(.block(.zero, [120, 50, 10]) - .block([20, 15, 5], [20, 10, 5]) - .block([80, 15, 5], [20, 10, 5])
                           - .fillet([120, 50, 5], [-1, -1, 0], 2, length: 10))),
        Case("patron-redondeo", "de 3 a 4 tacos", "Taco redondeado", repeated(4),
             gives: .solid(studs.reduce(board, +) - .fillet([40, 10, 15], [-1, -1, 0], 1, length: 10))),
        Case("patron-redondeo", "tacos al borde", "Taco redondeado", place(5, 0, 10),
             gives: .solid((0..<3).reduce(board) { $0 + .block([5 + 15 * Double($1), 0, 10], [5, 5, 10]) }
                           - .fillet([40, 5, 15], [-1, -1, 0], 1, length: 10))),
        Case("patron-redondeo", "de 3 a 2 tacos, sin el redondeado", "Taco redondeado", repeated(2), 
             gives: .stops(.lost, board + studs[0] + studs[1], repair: .init(near: [25, 10, 15], gives: board + studs[0] + studs[1] - .fillet([25, 10, 15], [-1, -1, 0], 1, length: 10)))),
        Case("copias", "pared movida en una copia y bolsillo a Y 12", "Pared movida", wall, place(20, 12, 5),
             gives: .solid((plate - .block([20, 12, 5], [20, 13, 5])).tripled)),

        // Twins: the two rims of a hole across a cylinder have the same names.
        Case("gemelas-redondeo", "cilindro de 50 mm", "Borde", set("Cilindro", .cylinder(20, 50)),
             gives: .removes(.cylinder(20, 50, at: [0, 0, 25]) - .cylinder(1.5, 50, at: [12, 0, 25]) - cross, near: front)),
        Case("gemelas-redondeo", "otro taladro anterior", "Borde", drilling("Taladros previos") { $0.rows = 2 },
             gives: .removesOrStop(.cylinder(20, 40, at: [0, 0, 20]) - .cylinder(1.5, 40, at: [12, 6, 20]) - .cylinder(1.5, 40, at: [12, -6, 20]) - cross, near: front)),
        Case("gemelas-giro", "cilindro girado 180° antes del taladro", "Borde", change("Giro") { operation in
            guard case .transform(let id, _) = operation else { fatalError("Not a placement") }
            operation = .transform(id, Placement(degrees: 180))
        }, gives: .removesOrStop(.cylinder(20, 40, at: [0, 0, 20]) - cross, near: front)),

        // Points and openings of a profile.
        Case("perfil-lado", "punto nuevo antes del lado", "Estirado", insertPoint(1, [30, -10]),
             gives: .solid(.block(.zero, [60, 45, 10]) + Solid(3000, at: [30, -10 / 3.0, 5]))),
        Case("perfil-punto", "punto borrado antes del lado", "Estirado", removePoint(1), gives: .solid(.block(.zero, [60, 45, 10]))),
        Case("perfil-punto", "punto que abre el lado borrado", "Estirado", removePoint(3), 
             gives: .stops(.lost, triangle, repair: .init(near: [0, 20, 5], gives: triangle + .block([-5, 0, 0], [5, 40, 10])))),
        Case("perfil-huecos", "hueco nuevo al final", "Borde", profile { $0.openings.append([30, 20, 3]) },
             gives: .solid(plate - left - right - third - .rim([45, 20, 10], 5, 1))),
        Case("perfil-huecos", "hueco nuevo antes del elegido", "Borde", profile { $0.openings.insert([30, 20, 3], at: 0) },
             gives: .solid(plate - left - right - third - .rim([45, 20, 10], 5, 1))),
        Case("perfil-huecos", "sin el hueco anterior", "Borde", profile { $0.openings.remove(at: 0) },
             gives: .solid(plate - right - .rim([45, 20, 10], 5, 1))),
        Case("perfil-huecos", "sin el hueco elegido", "Borde", profile { $0.openings.remove(at: 1) }, 
             gives: .stops(.lost, plate - left, repair: .init(near: [15, 20, 10], gives: plate - left - .rim([15, 20, 10], 5, 1)))),

        // Holes of a pattern, chosen by row and column.
        Case("taladros-rejilla", "de 3 a 4 columnas", "Borde", drilling { $0.columns = 4 },
             gives: .solid(panel - holes(8) - .rim([42.5, 40, 10], 3, 1))),
        Case("taladros-rejilla", "de 3 a 2 columnas", "Borde", drilling { $0.columns = 2 },
             gives: .solid(panel - holes(4) - .rim([57.5, 40, 10], 3, 1))),
        Case("taladros-rejilla", "de 3 a 1 columna, sin el agujero", "Borde", drilling { $0.columns = 1 }, 
             gives: .stops(.lost, panel - holes(2), repair: .init(near: [50, 40, 10], gives: panel - holes(2) - .rim([50, 40, 10], 3, 1)))),
        Case("taladros-rejilla", "de 2 a 3 filas", "Borde", drilling { $0.rows = 3 },
             gives: .solid(panel - holes(9) - .rim([50, 30, 10], 3, 1))),
        Case("taladros-rejilla", "copia girada 90° y 4 columnas", "Borde", turn, drilling { $0.columns = 4 },
             gives: .solid(wide + wide.turned([50, 30, 5], [200, 0, 0]))),
        Case("taladros-girados", "taladros repetidos en la pieza sin girar", "Borde", propose(["type": "update_copies", "target": "@Taladros"]),
             gives: .solid(panel - holes(6) + (panel - holes(6)).turned([50, 30, 5], [200, 0, 0]) - .rim([265, 40, 10], 3, 1))),
        Case("taladros-circulo", "de 4 a 6 agujeros", "Borde", drilling { $0.columns = 6 },
             gives: .solid(panel - holes(6) - .rim([60, 30 + 300.0.squareRoot(), 10], 3, 1))),

        // Revolution, loft, sweep and gear.
        Case("revolucion-extrusion", "esquina del perfil recortada", "Estirado", profile { try $0.trimCorner(1, distance: 3) },
             gives: .solid(.cylinder(20, 35, at: [0, 0, 17.5]) - .cylinder(10, 35, at: [0, 0, 17.5]) - Solid(171 * .pi, at: [0, 0, 77 / 76.0]))),
        Case("revolucion-extrusion", "revolución de 180°", "Estirado", change("Aro") { operation in
            guard case .revolve(let id, _) = operation else { fatalError("Not a revolution") }
            operation = .revolve(id, 180)
        }, gives: .solid(Solid(5250 * .pi, at: [0, 280 / (9 * .pi), 17.5]))),
        Case("transicion-redondeo", "punto nuevo en los dos perfiles", "Arista", insertPoint(1, [20, 0]), insertPoint(1, [20, 0], in: "Perfil superior"),
             gives: .solid(.block(.zero, [40, 40, 30]) - .fillet([40, 40, 15], [-1, -1, 0], 2, length: 30))),
        Case("transicion-extrusion", "punto nuevo en los dos perfiles", "Estirado", insertPoint(1, [20, 0]), insertPoint(1, [20, 10], in: "Perfil superior"),
             gives: .solid(Solid(28000, at: [20, 20, 165 / 14.0]) + .block([10, 10, 30], [20, 20, 5]))),
        Case("barrido-extrusion", "tramo nuevo al principio", "Estirado", insertPoint(0, [0, -20]),
             gives: .solid(.bar([[0, 0, -20], [0, 0, 0], [40, 0, 0], [40, 0, 35]], 5))),
        Case("engranaje-extrusion", "de 24 a 30 dientes", "Estirado", set("Engranaje", .gear(SpurGear(teeth: 30))),
             gives: .solid(.gear(SpurGear(teeth: 30), height: 10))),
        Case("engranaje-chaflan", "de 24 a 30 dientes", "Borde", set("Engranaje", .gear(SpurGear(teeth: 30))),
             gives: .solid(.gear(SpurGear(teeth: 30), height: 8) - .rim([0, 0, 8], 3, 1))),

        // Removed steps and proposals.
        Case("taladro-esquina", "sin el taladro", "Esquina", remove("Taladro"), gives: .solid(plate - corner)),
        Case("taladro-borde", "sin el taladro del borde", "Borde", remove("Taladro"), gives: .rejected),
        Case("bolsillo-redondeo", "propuesta que mueve el bolsillo y elige una arista de la pieza mostrada", "Esquina",
             propose(["type": "transform", "target": "@Herramienta", "resultRef": "@Posición", "dxMm": 20, "dyMm": -5, "dzMm": 5,
                      "axis": "Z", "degrees": 0, "copy": false],
                     ["type": "chamfer", "target": "@Esquina", "edgeNumber": 17, "distanceMm": 2]),
             gives: .solid(open - corner - .chamfer([60, 0, 5], [-1, 1, 0], 2, length: 10))),
        Case("bolsillo-redondeo", "propuesta que se lleva la esquina", "Esquina",
             propose(["type": "transform", "target": "@Herramienta", "resultRef": "@Posición", "dxMm": 50, "dyMm": 35, "dzMm": -5,
                      "axis": "Z", "degrees": 0, "copy": false]), gives: .rejected),

        // Several steps on the one that stops, and another piece.
        Case("cadena", "bolsillo que se lleva la esquina", "Esquina", place(50, 35, -5),
             gives: .stops(.lost, notched + blade + apart, repair: .init(near: [60, 0, 5], gives: finished + finished.moved([100, 0, 0]) + apart))),
        Case("copias-redondeo", "bolsillo que se lleva la esquina", "Esquina", place(50, 35, -5),
             gives: .stops(.lost, notched, repair: .init(near: [60, 0, 5], gives: (notched - .fillet([60, 0, 5], [-1, 1, 0], 2, length: 10)).tripled))),
        Case("propia-copia", "bolsillo que se lleva la esquina", "Esquina", place(50, 35, -5),
             gives: .stops(.lost, notched + notched.moved([60, 0, 0]),
                           repair: .init(near: [0, 0, 5], gives: notched + notched.moved([60, 0, 0]) - .fillet([0, 0, 5], [1, 1, 0], 2, length: 10)))),

        // A lying cylinder: there the engine swaps the rims with small changes.
    ] + [(20.0, "de arriba"), (0.0, "de abajo")].flatMap { z, which in
        let rim = add("Borde", on: "Taladro", near: [0, 0.5, z], .fillet, 1)
        return [
            Case("cilindro-tumbado", "borde \(which), altura 20,5", "Borde", rim, set("Cilindro", .cylinder(10, 20.5)),
                 gives: .removesOrStop(.cylinder(10, 20.5, at: [0, 0, 10.25]) - .crossing(1.5, 10, at: [0, 0.5, 10.25]), near: [0, 0.5, z + 0.25])),
            Case("cilindro-tumbado", "borde \(which), taladro de 3,2", "Borde", rim, change("Taladro") { operation in
                guard case .hole(let id, let plane, let u, let v, _) = operation else { fatalError("Not a hole") }
                operation = .hole(id, plane, u, v, 3.2)
            }, gives: .removesOrStop(.cylinder(10, 20, at: [0, 0, 10]) - .crossing(1.6, 10, at: [0, 0.5, 10]), near: [0, 0.5, z])),
        ]
    } + [
        Case("version-1", "bolsillo a Y −5", "Redondeo", place(20, -5, 5, "Transformar"), gives: .solid(open - corner)),
    ]
}

/// The engine interpolates each involute through 17 points, so a gear is not exactly the calculated one.
/// It also approximates the curve where two cylinders cross.
private func tolerance(_ name: String) -> Double {
    name.hasPrefix("engranaje") || name == "Transmision" ? 0.5 : name.hasPrefix("gemelas") || name == "cilindro-tumbado" ? 0.15 : 0.01
}

@MainActor
func checkReferences() async throws {
    // The order of a Set changes between runs. To compare what two of them save, give each one a folder to keep.
    let keep = ProcessInfo.processInfo.environment["OTRIFORM_REFERENCE_FILES"]
    let folder = keep.map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("referencias-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { if keep == nil { try? FileManager.default.removeItem(at: folder) } }
    func file(_ name: String) -> URL { URL(fileURLWithPath: "tests/referencias/\(name).otriform") }

    func settle(_ store: Workspace) async throws { while store.busy { try await Task.sleep(for: .milliseconds(1)) } }
    /// The error, if any. Nothing else may be pending.
    func apply(_ feature: Feature, to store: Workspace) async throws -> String? {
        store.issue = nil
        store.apply(feature)
        try await settle(store)
        return store.issue
    }
    func apply(_ change: Change, to store: Workspace) async throws -> String? {
        switch change {
        case .feature(let feature): return try await apply(feature, to: store)
        case .operations(let operations):
            do { store.resolveChat(try await store.proposeChat(operations, from: store.chatSnapshot).plan.id, approve: true) }
            catch { return error.localizedDescription }
            return store.issue
        }
    }
    func opened(_ url: URL) async throws -> Workspace {
        let store = Workspace()
        store.open(from: url)
        try await settle(store)
        return store
    }
    /// The same document made step by step, with the numbers the user would pick now.
    func rebuilt(_ project: Project) async throws -> Workspace {
        let store = Workspace()
        for feature in project.features {
            store.soloStep = feature.id
            if let issue = try await apply(feature, to: store) { store.issue = "Al rehacer: \(issue)"; break }
        }
        return store
    }
    // The moment shows a small feature that moved; the centroid of the whole piece hardly does.
    func same(_ a: Solid, _ b: Solid, _ name: String = "") -> Bool {
        abs(a.volume - b.volume) < tolerance(name) && length(a.moment - b.moment) < (tolerance(name) > 0.01 ? 10 : 1)
    }
    func text(_ solid: Solid) -> String {
        String(format: "%.3f mm³, centro (%.5f, %.5f, %.5f)", solid.volume, solid.centroid.x, solid.centroid.y, solid.centroid.z)
    }

    func removed(_ solid: Solid, _ after: Solid, near point: SIMD3<Double>) -> String? {
        let part = solid - after
        return part.volume > 0.01 && length(part.centroid - point) < 1.5 ? nil : "quita \(text(part)); correcto: cerca de (\(point.x), \(point.y), \(point.z))"
    }

    func bytes(_ project: Project) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try! encoder.encode(project.features) // saving raises the version of the document
    }
    func reopened(_ store: Workspace) async throws -> Workspace {
        let copy = folder.appendingPathComponent("copia.otriform")
        store.save(to: copy)
        try await settle(store)
        return try await opened(copy)
    }
    func sameBytes(_ a: Workspace, _ b: Workspace) async throws -> Bool {
        let files = [a, b].enumerated().map { ($1, folder.appendingPathComponent("bytes-\($0).otriform")) }
        for (store, url) in files { store.save(to: url); try await settle(store) }
        return try Data(contentsOf: files[0].1) == Data(contentsOf: files[1].1)
    }

    /// The step with the lost reference, and everything built on it, which points to it.
    func expectedStops(_ project: Project, _ step: String, _ cause: StepStop.Cause) -> [UUID: StepStop.Cause] {
        let root = project.features.first { $0.title == "Boceto de " + step } ?? project.features.first { $0.title == step }!
        return project.features.reduce(into: [root.id: cause]) { found, feature in
            if feature.operation.inputs.contains(where: { found[$0] != nil }) { found[feature.id] = .dependency(root.id) }
        }
    }
    /// `earlier` is the document before the stop: the step must keep its reference to be repaired or to come back.
    func wrongStops(_ store: Workspace, _ expected: [UUID: StepStop.Cause], _ earlier: Project) -> String? {
        func list(_ stops: [UUID: StepStop.Cause]) -> String {
            let names = Dictionary(uniqueKeysWithValues: store.project.features.map { ($0.id, $0.title) })
            return stops.map { id, cause in
                if case .dependency(let root) = cause { "\(names[id] ?? "?") por \(names[root] ?? "?")" } else { "\(names[id] ?? "?") \(cause)" }
            }.sorted().joined(separator: ", ")
        }
        let found = store.stops.mapValues(\.cause), shown = Set(store.bodies.map(\.id))
        guard found == expected else { return "se detienen [\(list(found))]; correcto: [\(list(expected))]" }
        guard store.stops.values.allSatisfy({ !$0.message.isEmpty }) else { return "falta el motivo de un paso detenido" }
        guard shown.isDisjoint(with: expected.keys) else { return "se ve un paso detenido" }
        for feature in store.project.features where expected[feature.id] != nil {
            if let selection = feature.operation.selection, expected[feature.id] == .lost || expected[feature.id] == .ambiguous {
                guard shown.contains(selection.body) else { return "no se ve el cuerpo de entrada" }
            }
            guard feature.operation == earlier.features.first(where: { $0.id == feature.id })?.operation else { return "el paso detenido «\(feature.title)» cambió" }
        }
        return nil
    }
    func repaired(_ store: Workspace, _ stops: [UUID: StepStop.Cause], near point: SIMD3<Double>, number: UInt32? = nil) -> Feature {
        var feature = store.project.features.first { stops[$0.id] == .lost || stops[$0.id] == .ambiguous }!
        var selection = feature.operation.selection!
        let body = store.bodies.first { $0.id == selection.body }!, edge = selection.edge != 0
        let next = number ?? body.number(near: point, edge: edge)
        if edge { selection.edge = next } else { selection.face = next }
        (selection.faceReference, selection.edgeReference) = (nil, nil)
        feature.operation.selection = selection
        return feature
    }

    /// What went wrong, or nil.
    func problem(_ item: Case, in store: Workspace) async throws -> String? {
        guard store.issue == nil else { return "no se abre: \(store.issue!)" }
        guard abs(Solid(store.bodies).volume - documents[item.document]!) < tolerance(item.document) else { return "antes de editar: \(text(Solid(store.bodies)))" }
        for edit in item.edits.dropLast() {
            if let issue = try await apply(edit(store.project), to: store) { return "se detiene en una edición anterior: \(issue)" }
        }
        let before = Solid(store.bodies), revision = store.revision, last = item.edits.last!(store.project)
        var original: Feature?
        if case .feature(let feature) = last { original = store.project.features.first { $0.id == feature.id } }
        let steps = store.project, kept = bytes(steps)
        let issue = try await apply(last, to: store), after = Solid(store.bodies)
        if case .rejected = item.expected {
            guard let issue else { return "sigue sin avisar: \(text(after))" }
            guard issue.contains(item.step) else { return "el error no nombra «\(item.step)»: \(issue)" }
            return store.revision == revision && !store.hasProposal && store.stops.isEmpty && bytes(store.project) == kept && same(before, after) ? nil : "el rechazo cambió el documento"
        }
        if let issue { return "se rechaza: \(issue)" }
        var stopped: [UUID: StepStop.Cause] = [:]
        switch item.expected {
        case .solid(let solid): guard same(solid, after, item.document) else { return "\(text(after)); correcto: \(text(solid))" }
        case .volume(let volume): guard abs(volume - after.volume) < 0.01 else { return String(format: "%.3f mm³; correcto: %.3f mm³", after.volume, volume) }
        case .removesOrStop(let solid, _) where !store.stops.isEmpty:
            stopped = expectedStops(store.project, item.step, .ambiguous)
            guard same(solid, after, item.document) else { return "detenido, muestra \(text(after)); correcto: \(text(solid))" }
        case .removes(let solid, let point), .removesOrStop(let solid, let point): if let wrong = removed(solid, after, near: point) { return wrong }
        case .stops(let cause, let solid, _):
            stopped = expectedStops(store.project, item.step, cause)
            guard same(solid, after) else { return "\(store.stops.isEmpty ? "sigue sin avisar" : "detenido"): \(text(after)); correcto: \(text(solid))" }
        case .rejected: break
        }
        if let wrong = wrongStops(store, stopped, steps) { return wrong }

        store.moveHistory(back: true)
        try await settle(store)
        guard store.issue == nil, store.stops.isEmpty, same(Solid(store.bodies), before), bytes(store.project) == kept else {
            return "deshacer da \(store.issue ?? text(Solid(store.bodies)))"
        }
        store.moveHistory(back: false)
        try await settle(store)
        guard store.issue == nil, same(Solid(store.bodies), after) else { return "rehacer da \(store.issue ?? text(Solid(store.bodies)))" }
        if let wrong = wrongStops(store, stopped, steps) { return "al rehacer, \(wrong)" }
        let saved = try await reopened(store)
        guard saved.issue == nil, !saved.dirty, same(Solid(saved.bodies), after) else { return "al reabrir: \(saved.issue ?? text(Solid(saved.bodies)))" }
        if let wrong = wrongStops(saved, stopped, steps) { return "al reabrir, \(wrong)" }
        guard try await sameBytes(store, saved) else { return "reabrir y guardar cambia los bytes" }
        if case .stops(_, _, let repair?) = item.expected {
            let fixed = try await reopened(store)
            if let issue = try await apply(repaired(fixed, stopped, near: repair.point), to: fixed) { return "no se repara: \(issue)" }
            for (moment, now) in [("reparado", fixed), ("reparado y reabierto", try await reopened(fixed))] {
                guard now.issue == nil, now.stops.isEmpty, same(Solid(now.bodies), repair.solid) else {
                    return "\(moment): \(now.issue ?? text(Solid(now.bodies))); correcto: \(text(repair.solid))"
                }
            }
            fixed.moveHistory(back: true)
            try await settle(fixed)
            guard same(Solid(fixed.bodies), after), wrongStops(fixed, stopped, steps) == nil else { return "deshacer la reparación da \(text(Solid(fixed.bodies)))" }
        }
        guard let original else { return nil }
        let back = try await apply(original, to: saved)
        guard back == nil, saved.stops.isEmpty, same(Solid(saved.bodies), before) else { return "al volver a la medida original: \(back ?? text(Solid(saved.bodies)))" }
        guard stopped.isEmpty || bytes(saved.project) == kept else { return "volver a la medida original no recupera la referencia" }
        return nil
    }

    var failures: [String] = []
    let found = Set(try FileManager.default.contentsOfDirectory(atPath: "tests/referencias").filter { $0.hasSuffix(".otriform") })
    if found != Set(documents.keys.map { $0 + ".otriform" }) { failures.append("tests/referencias no coincide con la tabla de documentos") }
    // Opening migrates in memory only, and always the same way.
    let gears = [(20, 1.5), (40, 1.5), (24, 1.5)].map { Solid.gear(SpurGear(teeth: $0.0, module: $0.1), height: 8).volume }
    let sources = documents.map { ($0.key, file($0.key), $0.value) }
        + [("Transmision", URL(fileURLWithPath: "examples/Transmision.otriform"), gears.reduce(Solid.bearing(Bearing()), +))]
    for (name, url, volume) in sources.sorted(by: { $0.0 < $1.0 }) {
        let data = try Data(contentsOf: url), raw = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let version = name == "version-1" ? 1 : name == "Transmision" ? raw?["schemaVersion"] as? Int : 7
        if raw?["schemaVersion"] as? Int != version { failures.append("\(name): el documento no es de versión \(version!)") }
        let project = try JSONDecoder().decode(Project.self, from: data), got = Solid(try Kernel.bodies(project))
        if abs(got.volume - volume) >= tolerance(name) { failures.append("\(name) sin editar: \(got.volume) mm³; correcto: \(volume) mm³") }
        var saved: [Data] = []
        // Twice from the original and once from what was saved.
        for i in 0..<3 {
            let copy = folder.appendingPathComponent("\(name)-\(i).otriform")
            let store = try await opened(i < 2 ? url : folder.appendingPathComponent("\(name)-0.otriform"))
            if store.dirty || store.issue != nil || !same(Solid(store.bodies), got) {
                failures.append("\(name): abrirlo lo modifica o falla. \(store.issue ?? text(Solid(store.bodies)))")
            }
            store.save(to: copy)
            try await settle(store)
            if let issue = store.issue { failures.append("\(name): no se guarda. \(issue)") } else { saved.append(try Data(contentsOf: copy)) }
        }
        if Set(saved).count > 1 { failures.append("\(name): dos aperturas no guardan los mismos bytes") }
        if try Data(contentsOf: url) != data { failures.append("\(name): abrirlo cambia el archivo") }
    }
    let all = cases()
    for item in all {
        let project = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file(item.document)))
        for (origin, store) in [("documento", try await opened(file(item.document))), ("nuevo", try await rebuilt(project))] {
            if let problem = try await problem(item, in: store) { failures.append("\(item.document) · \(item.edit) · \(origin): \(problem)") }
        }
    }

    // A document that already has stopped steps still takes other changes, by hand or proposed.
    let chain = try await opened(file("cadena"))
    let steps = chain.project
    if case .feature(let move) = place(50, 35, -5)(steps) { _ = try await apply(move, to: chain) }
    let stopped = expectedStops(chain.project, "Esquina", .lost)
    if let wrong = wrongStops(chain, stopped, steps) { failures.append("cadena, con pasos detenidos: \(wrong)") } else {
        chain.save(to: folder.appendingPathComponent("cadena-detenida.otriform")) // stays there to compare two runs
        try await settle(chain)
        let shown = Solid(chain.bodies), revision = chain.revision
        for step in [repaired(chain, stopped, near: .zero, number: 999),
                     Feature(operation: .detail(steps.features.first { $0.title == "Bolsillo" }!.id, Detail(kind: .fillet, face: 0, edge: 999), 1), name: "Nuevo")] {
            let issue = try await apply(step, to: chain)
            if issue == nil || chain.revision != revision { failures.append("cadena: se acepta «\(step.title)» en una arista que no existe") }
        }
        let extra = Solid.block([200, 0, 10], [10, 10, 10]) - .fillet([210, 10, 15], [-1, -1, 0], 1, length: 10)
        for (how, edit) in [("a mano", set("Aparte", .box(10, 10, 20))),
                            ("propuesto", propose(["type": "set_parameter", "featureId": "@Aparte", "parameter": "height", "valueMm": 20]))] {
            let issue = try await apply(edit(chain.project), to: chain)
            if issue != nil || !same(Solid(chain.bodies), shown + extra) { failures.append("cadena, otra pieza \(how): \(issue ?? text(Solid(chain.bodies)))") }
            if let wrong = wrongStops(chain, stopped, steps) { failures.append("cadena, otra pieza \(how): \(wrong)") }
            chain.moveHistory(back: true)
            try await settle(chain)
        }
    }
    // What a document with stopped steps refuses, and the ways out of it.
    func step(_ name: String) -> Feature { steps.features.first { $0.title == name }! }
    let halted = Solid(chain.bodies), kept = bytes(chain.project)
    func unchanged() -> Bool { !chain.hasProposal && chain.stops.mapValues(\.cause) == stopped && bytes(chain.project) == kept && same(Solid(chain.bodies), halted) }
    // A new step on a body kept in view for a stopped one, or on the stopped one, names it.
    let twist = Placement(x: 0, y: 80, z: 0, copy: true)
    for (what, operation, name) in [
        ("otro redondeo en el cuerpo de entrada", Operation.detail(step("Bolsillo").id, Detail(kind: .fillet, face: 0, edge: chain.bodies.first { $0.id == step("Bolsillo").id }?
            .number(near: [60, 0, 5], edge: true) ?? 0), 1), "Esquina"),
        ("una perforación en el cuerpo de entrada", .hole(step("Bolsillo").id, .xy, 10, 32, 4), "Esquina"),
        ("una copia del cuerpo de entrada", .transform(step("Bolsillo").id, twist), "Esquina"),
        ("una perforación en la herramienta", .hole(step("Cuchilla colocada").id, .xy, 2, 2, 1), "Rebaje"),
        ("una perforación en el paso detenido", .hole(step("Esquina").id, .xy, 10, 32, 4), "Esquina"),
    ] {
        let issue = try await apply(Feature(operation: operation, name: "Nuevo"), to: chain)
        if issue?.contains("«\(name)»") != true || !unchanged() { failures.append("cadena detenida, \(what): \(issue ?? "se acepta")") }
    }
    // Neither the stopped step nor one that depends on it takes another measure.
    for (name, edit) in [("Esquina", change("Esquina") { if case .detail(let id, let detail, _) = $0 { $0 = .detail(id, detail, 1) } }),
                         ("Taladro", change("Taladro") { if case .hole(let id, let plane, let u, let v, _) = $0 { $0 = .hole(id, plane, u, v, 6) } }),
                         ("Copia", place(150, 0, 0, "Copia"))] {
        let issue = try await apply(edit(chain.project), to: chain)
        if issue?.contains(name) != true || !unchanged() { failures.append("cadena detenida, otra medida en \(name): \(issue ?? "se acepta")") }
    }

    // MCP does not export part of a design, nor propose one that stops a step.
    func ask(_ store: Workspace, _ tool: String, _ operations: [AgentOperation]? = nil) async -> AgentReply {
        await store.agentCall(AgentRequest(token: store.session!.token, tool: tool, documentId: store.project.documentId,
            bodyId: operations == nil ? step("Canto aparte").id : nil, baseRevision: store.revision, requestId: UUID().uuidString, planId: nil,
            operations: operations, format: operations == nil ? "step" : nil, buildVolumeMm: nil))
    }
    let sound = try await opened(file("cadena")), entire = Solid(sound.bodies)
    for store in [chain, sound] { store.startAgent() }
    defer { for store in [chain, sound] { store.stopAgent() } }
    if chain.session == nil || sound.session == nil { failures.append("no se abre la sesión MCP") } else {
        let refused = await ask(chain, "propose_export")
        if refused.error?.hasPrefix("STOPPED_STEPS") != true || refused.planId != nil || !unchanged() { failures.append("MCP exporta con pasos detenidos: \(refused.error ?? "sin error")") }
        let moving = propose(["type": "transform", "target": "@Herramienta", "resultRef": "@Posición", "dxMm": 50, "dyMm": 35, "dzMm": -5,
                              "axis": "Z", "degrees": 0, "copy": false])
        if case .operations(let operations) = moving(sound.project) {
            let reply = await ask(sound, "propose_design", operations)
            if reply.error?.contains("Esquina") != true || sound.hasProposal || !sound.stops.isEmpty || bytes(sound.project) != bytes(steps) {
                failures.append("MCP propone detener un paso: \(reply.error ?? "se acepta")")
            }
        }
        let accepted = await ask(sound, "propose_export")
        if accepted.status != "pending_approval" { failures.append("MCP no exporta un diseño completo: \(accepted.error ?? "sin error")") }
        if let plan = accepted.planId { sound.commitLocallyApprovedPlan(plan, destination: nil) }
    }

    // A proposal that puts the pocket back, and removing steps. What was built on a removed step goes on from its input.
    let rest = Solid(40 * .pi, at: [10, 32, 5]) + .block(.zero, [5, 5, 10])
    let plate = Solid.block(.zero, [60, 40, 10]), corner = Solid.fillet([60, 40, 5], [-1, -1, 0], 2, length: 10)
    let part = Solid.block([200, 0, 0], [10, 10, 10]), canto = Solid.fillet([210, 10, 5], [-1, -1, 0], 1, length: 10)
    func twice(_ solid: Solid) -> Solid { solid + solid.moved([100, 0, 0]) }
    let back = propose(["type": "transform", "target": "@Herramienta", "resultRef": "@Posición", "dxMm": 20, "dyMm": 15, "dzMm": 5,
                        "axis": "Z", "degrees": 0, "copy": false])
    for (how, name, correct, stay) in [
        ("propuesta que devuelve el bolsillo", nil, entire, false),
        ("sin Esquina", "Esquina", twice(plate - .block([50, 35, 0], [10, 5, 10]) - rest) + part - canto, false),
        ("sin Bolsillo", "Bolsillo", twice(plate - corner - rest) + part - canto + .block([50, 35, -5], [20, 10, 20]), false),
        ("sin Canto aparte", "Canto aparte", halted + canto, true),
    ] as [(String, String?, Solid, Bool)] {
        chain.issue = nil
        if let name { chain.remove(step(name).id); try await settle(chain) } else { _ = try await apply(back(chain.project), to: chain) }
        for (moment, now) in [("", chain), (" y reabrir", try await reopened(chain))] {
            if now.issue != nil || now.stops.mapValues(\.cause) != (stay ? stopped : [:]) || !same(Solid(now.bodies), correct) {
                failures.append("cadena detenida, \(how)\(moment): \(now.issue ?? "\(now.stops.count) detenidos, \(text(Solid(now.bodies)))"); correcto: \(text(correct))")
            }
        }
        chain.moveHistory(back: true)
        try await settle(chain)
        if !unchanged() { failures.append("cadena detenida, \(how): deshacer no vuelve al documento detenido") }
    }
    // By hand, removing the step that made an edge stops the one that used it. A body others start from stays.
    let rim = try await opened(file("taladro-borde")), before = rim.project
    rim.remove(before.features.first { $0.title == "Taladro" }!.id)
    try await settle(rim)
    let lost = Dictionary(uniqueKeysWithValues: before.features.filter { $0.title == "Borde" }.map { ($0.id, StepStop.Cause.lost) })
    if rim.issue != nil || rim.stops.mapValues(\.cause) != lost || !same(Solid(rim.bodies), plate) {
        failures.append("quitar el taladro del borde: \(rim.issue ?? "\(rim.stops.count) detenidos, \(text(Solid(rim.bodies)))")")
    }
    sound.remove(step("Placa").id)
    try await settle(sound)
    if sound.issue == nil || bytes(sound.project) != bytes(steps) || !same(Solid(sound.bodies), entire) { failures.append("quitar la placa de la que parte todo: \(sound.issue ?? "se acepta")") }

    // A number that never got a reference: the edit fails and names the step instead of stopping it.
    let bare = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file("cadena")))
    for (y, z) in [(35.0, -5.0), (0, 5)] {
        guard case .feature(let move) = place(50, y, z)(bare) else { continue }
        var edited = bare
        edited.features[edited.features.firstIndex { $0.id == move.id }!] = move
        do {
            let result = try Kernel.regenerate(edited, from: bare)
            failures.append("número sin referencia: se acepta con \(result.stops.count) pasos detenidos")
        } catch { if !error.localizedDescription.contains("Esquina") { failures.append("número sin referencia: \(error.localizedDescription)") } }
    }

    // An optimized build drops the message of a precondition.
    if !failures.isEmpty { FileHandle.standardError.write(Data(("\nReferencias, \(failures.count) fallos:\n" + failures.joined(separator: "\n") + "\n").utf8)) }
    precondition(failures.isEmpty, "\(failures.count) references failed.")
    print("Persistent references passed: \(all.count) edits.")
}
