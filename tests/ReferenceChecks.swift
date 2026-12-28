import Foundation
import simd

/// Volume and centroid worked out by hand, without the engine.
private struct Solid {
    var volume = 0.0, moment = SIMD3<Double>.zero
    var centroid: SIMD3<Double> { moment / volume }

    static func + (a: Solid, b: Solid) -> Solid { Solid(volume: a.volume + b.volume, moment: a.moment + b.moment) }
    static func - (a: Solid, b: Solid) -> Solid { Solid(volume: a.volume - b.volume, moment: a.moment - b.moment) }

    init(volume: Double, moment: SIMD3<Double>) { (self.volume, self.moment) = (volume, moment) }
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

    /// Together with a copy at X 100 and its reflection on X −20, like «copias».
    var tripled: Solid { Solid(volume: 3 * volume, moment: moment * [1, 3, 3] + [60 * volume, 0, 0]) }
}

private enum Outcome {
    case solid(Solid)
    /// Only the volume, where the centroid adds nothing.
    case volume(Double)
    /// The step must refuse to continue, with an error that names it.
    case stop
    /// Stopping is also safe here, because the sketch does not say which side is which.
    case solidOrStop(Solid)
}

private typealias Edit = (Project) -> Feature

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
        var feature = project.features.first { $0.name == step }!
        body(&feature.operation)
        return feature
    }
}

private func set(_ step: String, _ operation: Operation) -> Edit { change(step) { $0 = operation } }

private func place(_ x: Double, _ y: Double, _ z: Double) -> Edit {
    change("Posición") { operation in
        guard case .transform(let id, _) = operation else { fatalError("Not a placement") }
        operation = .transform(id, Placement(x: x, y: y, z: z))
    }
}

private func profile(_ body: @escaping (inout PolygonSketch) throws -> Void) -> Edit {
    change("Perfil") { operation in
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
    { project in Feature(operation: operation(project.features.first { $0.name == step }!.id), name: name) }
}

/// Every document in tests/referencias, written by version 7, and its volume there.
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
    let fillet = add("Esquina", on: "Copia") { .detail($0, Detail(kind: .fillet, face: 0, edge: 15), 2) }
    let press = add("Estirado", on: "Copia") { .press($0, 4, 2) }
    let hole = add("Taladro", on: "Esquina") { .hole($0, .xy, 10, 32, 4) }
    let bore = Solid(40 * .pi, at: [10, 32, 5])

    return [
        // Fillet, chamfer and contour.
        Case("bolsillo-redondeo", "bolsillo a Y −5", "Esquina", place(20, -5, 5), gives: .solid(open - corner)),
        Case("bolsillo-redondeo", "agujero nuevo y bolsillo a Y −5", "Esquina", hole, place(20, -5, 5), gives: .solid(open - corner - bore)),
        Case("bolsillo-redondeo", "bolsillo que acorta la esquina", "Esquina", place(50, 35, 5),
             gives: .solid(plate - .block([50, 35, 5], [10, 5, 5]) - .fillet([60, 40, 2.5], [-1, -1, 0], 2, length: 5))),
        Case("bolsillo-redondeo", "bolsillo que se lleva la esquina", "Esquina", place(50, 35, -5), gives: .stop),
        Case("bolsillo-redondeo", "placa de 80 mm", "Esquina", set("Placa", .box(80, 40, 10)),
             gives: .solid(.block(.zero, [80, 40, 10]) - .block([20, 15, 5], [20, 10, 5]) - .fillet([80, 40, 5], [-1, -1, 0], 2, length: 10))),
        Case("bolsillo-redondeo", "agujero nuevo en otra zona", "Esquina", hole,
             gives: .solid(whole - corner - bore)),
        Case("bolsillo-chaflan", "bolsillo a Y −5", "Esquina", place(20, -5, 5), gives: .solid(open - bevel)),
        Case("bolsillo-chaflan", "bolsillo que se lleva la esquina", "Esquina", place(50, 35, -5), gives: .stop),
        Case("importada-redondeo", "bolsillo a Y −5", "Esquina", place(20, -5, 5), gives: .solid(open - corner)),
        Case("saliente-chaflan", "saliente a X 40", "Esquina", place(40, 15, 10),
             gives: .solid(plate + .block([40, 15, 10], [20, 10, 10]) - bevel)),
        Case("bolsillo-contorno", "bolsillo a X −5", "Contorno", place(-5, 15, 5), gives: .volume(23250 - (50 - 4 / 3.0))),
        Case("cilindro-chaflan", "taladro ciego", "Borde inferior", place(30, 20, 5), gives: .stop),

        // Shell.
        Case("prolongada-vaciado", "prolongación de 20 mm", "Vaciado lateral", set("Herramienta", .box(30, 20, 10)),
             gives: .solid(plate + .block([60, 0, 0], [30, 20, 10]) - .block([2, 2, 2], [56, 36, 6]) - .block([58, 2, 2], [32, 16, 6])
                           - .fillet([58, 18, 5], [1, 1, 0], 2, length: 6))), // the wall goes round the inner corner
        Case("prolongada-vaciado", "prolongación dentro de la placa", "Vaciado lateral", place(20, 0, 0), gives: .stop),
        Case("muesca-vaciado", "muesca que parte la cara en dos", "Vaciado superior", place(20, -5, 5), gives: .stop),
        Case("perfil-vaciado", "esquina del perfil recortada", "Vaciado superior", profile { try $0.trimCorner(2, distance: 5) },
             gives: .solid(trimmed(60, 40, height: 10) - hollow)),

        // Pressed face.
        Case("perfil-tapa", "esquina del perfil recortada", "Estirado", profile { try $0.trimCorner(2, distance: 5) },
             gives: .solid(trimmed(60, 40, height: 15))),
        Case("perfil-tapa", "hueco en el perfil", "Estirado", profile { $0.openings = [[30, 20, 5]] },
             gives: .solid(.block(.zero, [60, 40, 15]) - Solid(375 * .pi, at: [30, 20, 7.5]))),
        Case("perfil-tapa", "perfil en el plano XZ", "Estirado", profile { $0.plane = .xz }, gives: .solid(.block(.zero, [60, 15, 40]))),
        Case("perfil-lado", "otra esquina del perfil recortada", "Estirado", profile { try $0.trimCorner(0, distance: 5) },
             gives: .solidOrStop(trimmed(0, 0, height: 10) + .block([0, 40, 0], [60, 5, 10]))),
        Case("prolongada-extrusion", "prolongación de 15 mm de alto", "Estirado", set("Herramienta", .box(30, 40, 15)),
             gives: .solid(.block(.zero, [60, 45, 10]) + .block([60, 0, 0], [30, 45, 15]))),
        Case("agujero-extrusion", "taladro en el plano YZ", "Estirado", drill(.yz, 20, 5),
             gives: .solid(.block(.zero, [60, 45, 10]) - Solid(960 * .pi, at: [30, 20, 5]))),
        Case("bolsillo-pared", "bolsillo a Y 35, sin esa pared", "Pared movida", place(20, 35, 5), gives: .stop),
        Case("bolsillo-pared", "bolsillo a Y 12", "Pared movida", place(20, 12, 5), gives: .solid(plate - .block([20, 12, 5], [20, 13, 5]))),
        Case("muesca-extrusion", "muesca que parte la cara en dos", "Estirado", place(20, -5, 5), gives: .stop),
        Case("ranura-extrusion", "ranura que deja solo la otra parte", "Estirado", place(-5, -5, 5), gives: .stop),
        Case("ranura-extrusion", "ranura a X 10", "Estirado", place(10, -5, 5),
             gives: .solid(plate - .block([10, 0, 5], [20, 40, 5]) + .block([0, 0, 10], [10, 40, 2]))),

        // Edges that split.
        Case("muesca-redondeo", "muesca que parte la arista en dos", "Canto", place(20, -5, 5), gives: .stop),
        Case("ranura-redondeo", "ranura que deja solo la otra parte", "Canto", place(-5, -5, 5), gives: .stop),
        Case("ranura-redondeo", "ranura a X 10", "Canto", place(10, -5, 5), 
             gives: .solid(plate - .block([10, 0, 5], [20, 40, 5]) - .fillet([5, 0, 10], [0, 1, -1], 2, length: 10))),

        // Sketch on a face.
        Case("bolsillo-relieve", "bolsillo a X −5", "Resalte", place(-5, 15, 5), gives: .solid(side + .block([25, 40, 3], [10, 3, 4]))),
        Case("saliente-corte", "saliente de lado a lado", "Cajera", set("Herramienta", .box(60, 10, 10)), place(0, 15, 10),
             gives: .solid(plate + .block([0, 15, 10], [60, 10, 10]) - .block([25, 15, 0], [10, 10, 3]))),
        Case("bolsillo-pared-boceto", "bolsillo a Y 35, sin esa pared", "Nicho", place(20, 35, 5), gives: .stop),
        Case("bolsillo-pared-boceto", "bolsillo a Y 12", "Nicho", place(20, 12, 5),
             gives: .solid(plate - .block([20, 12, 5], [20, 10, 5]) - .block([28, 22, 6.5], [4, 3, 2]))),
        Case("muesca-boceto", "muesca que parte la cara en dos", "Marca", place(20, -5, 5), gives: .stop),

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
        Case("patron-redondeo", "de 3 a 2 tacos, sin el redondeado", "Taco redondeado", repeated(2), gives: .stop),
    ]
}

@MainActor
func checkReferences() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("referencias-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func file(_ name: String) -> URL { URL(fileURLWithPath: "tests/referencias/\(name).otriform") }

    func settle(_ store: Workspace) async throws { while store.busy { try await Task.sleep(for: .milliseconds(1)) } }
    /// The error, if any. Nothing else may be pending.
    func apply(_ feature: Feature, to store: Workspace) async throws -> String? {
        store.issue = nil
        store.apply(feature)
        try await settle(store)
        return store.issue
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
    func same(_ a: Solid, _ b: Solid) -> Bool { abs(a.volume - b.volume) < 0.01 && length(a.moment - b.moment) < 1 }
    func text(_ solid: Solid) -> String {
        String(format: "%.3f mm³, centro (%.5f, %.5f, %.5f)", solid.volume, solid.centroid.x, solid.centroid.y, solid.centroid.z)
    }

    /// What went wrong, or nil.
    func problem(_ item: Case, in store: Workspace) async throws -> String? {
        guard store.issue == nil else { return "no se abre: \(store.issue!)" }
        guard abs(Solid(store.bodies).volume - documents[item.document]!) < 0.01 else { return "antes de editar: \(text(Solid(store.bodies)))" }
        for edit in item.edits.dropLast() {
            if let issue = try await apply(edit(store.project), to: store) { return "se detiene en una edición anterior: \(issue)" }
        }
        let before = Solid(store.bodies), revision = store.revision, last = item.edits.last!(store.project)
        let original = store.project.features.first { $0.id == last.id }
        let issue = try await apply(last, to: store), after = Solid(store.bodies)
        if let issue {
            switch item.expected {
            case .solid, .volume: return "se detiene: \(issue)"
            case .stop, .solidOrStop: break
            }
            guard issue.contains(item.step) else { return "el error no nombra «\(item.step)»: \(issue)" }
            return store.revision == revision && same(before, after) ? nil : "el error cambió el documento"
        }
        switch item.expected {
        case .solid(let solid), .solidOrStop(let solid): guard same(solid, after) else { return "\(text(after)); correcto: \(text(solid))" }
        case .volume(let volume): guard abs(volume - after.volume) < 0.01 else { return String(format: "%.3f mm³; correcto: %.3f mm³", after.volume, volume) }
        case .stop: return "sigue sin avisar: \(text(after))"
        }

        store.moveHistory(back: true)
        try await settle(store)
        guard same(Solid(store.bodies), before) else { return "deshacer da \(text(Solid(store.bodies)))" }
        store.moveHistory(back: false)
        try await settle(store)
        guard same(Solid(store.bodies), after) else { return "rehacer da \(text(Solid(store.bodies)))" }
        let copy = folder.appendingPathComponent("copia.otriform")
        store.save(to: copy)
        try await settle(store)
        let saved = try await opened(copy)
        guard saved.issue == nil, same(Solid(saved.bodies), after) else { return "al reabrir: \(saved.issue ?? text(Solid(saved.bodies)))" }
        guard let original else { return nil }
        let back = try await apply(original, to: saved)
        guard back == nil, same(Solid(saved.bodies), before) else { return "al volver a la medida original: \(back ?? text(Solid(saved.bodies)))" }
        return nil
    }

    var failures: [String] = []
    let found = Set(try FileManager.default.contentsOfDirectory(atPath: "tests/referencias").filter { $0.hasSuffix(".otriform") })
    if found != Set(documents.keys.map { $0 + ".otriform" }) { failures.append("tests/referencias no coincide con la tabla de documentos") }
    for (name, volume) in documents.sorted(by: { $0.key < $1.key }) {
        let data = try Data(contentsOf: file(name)), raw = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let project = try JSONDecoder().decode(Project.self, from: data), got = Solid(try Kernel.bodies(project)).volume
        if raw?["schemaVersion"] as? Int != 7 { failures.append("\(name): el documento no es de versión 7") }
        if abs(got - volume) >= 0.01 { failures.append("\(name) sin editar: \(got) mm³; correcto: \(volume) mm³") }
        let store = try await opened(file(name))
        if store.dirty || store.issue != nil { failures.append("\(name): abrirlo lo modifica o falla. \(store.issue ?? "")") }
    }
    let all = cases()
    for item in all {
        let project = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file(item.document)))
        for (origin, store) in [("versión 7", try await opened(file(item.document))), ("nuevo", try await rebuilt(project))] {
            if let problem = try await problem(item, in: store) { failures.append("\(item.document) · \(item.edit) · \(origin): \(problem)") }
        }
    }
    // An optimized build drops the message of a precondition.
    if !failures.isEmpty { FileHandle.standardError.write(Data(("\nReferencias, \(failures.count) fallos:\n" + failures.joined(separator: "\n") + "\n").utf8)) }
    precondition(failures.isEmpty, "\(failures.count) references failed.")
    print("Persistent references passed: \(all.count) edits.")
}
