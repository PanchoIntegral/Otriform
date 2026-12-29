import CryptoKit
import Foundation
import OtriformEngine
import simd

// Whatever the engine keeps from one edit to the next, a document has to look as if it had been calculated from nothing.
// Every state is recorded first and compared at the end, so that the comparison does not push out what was kept.

// MARK: - From nothing

/// What a workspace shows after a step of the test. It goes from one process to another.
struct Shown: Codable {
    struct Part: Codable {
        let id: UUID, volume: Double, centroid: SIMD3<Double>, finish: String, material: String, motion: String, mesh: String
        let faces: [UInt32: Piece], edges: [UInt32: Piece]
    }
    struct Piece: Codable {
        var points = 0, low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
    }
    let label: String
    let project: Project
    let parts: [Part]
    let stops: [UUID: String]

    @MainActor init(_ label: String, _ store: Workspace) {
        self.init(label, project: store.project, bodies: store.bodies, stops: store.stops)
    }
    init(_ label: String, project: Project, bodies: [Body], stops: [UUID: StepStop]) {
        func pieces(_ points: [FXVertex]) -> [UInt32: Piece] {
            points.reduce(into: [:]) { found, v in
                let p = SIMD3(v.x, v.y, v.z)
                found[v.face, default: Piece()].points += 1
                found[v.face]!.low = simd_min(found[v.face]!.low, p)
                found[v.face]!.high = simd_max(found[v.face]!.high, p)
            }
        }
        func digest(_ body: Body) -> String {
            var hash = SHA256()
            for points in [body.vertices, body.outlines] { points.withUnsafeBytes { hash.update(bufferPointer: $0) } }
            return hash.finalize().description
        }
        (self.label, self.project) = (label, project)
        parts = bodies.map {
            Part(id: $0.id, volume: $0.volume, centroid: $0.centroid, finish: "\($0.finish)", material: $0.material.map { "\($0)" } ?? "sin material",
                 motion: "\($0.motion)", mesh: digest($0), faces: pieces($0.vertices), edges: pieces($0.outlines))
        }
        self.stops = stops.mapValues { "\($0.message) \($0.cause)" }
    }
    /// Other bodies in the same document.
    init(_ label: String, _ parts: [Part], of other: Shown) { (self.label, self.parts, project, stops) = (label, parts, other.project, other.stops) }
}

private struct Request: Codable { let project: Project, shown: Project?, needed: Set<UUID> }
private struct Answer: Codable { var shown: Shown?, refusal: String? }

/// The whole calculation in a process of its own, where nothing can be left from before.
@MainActor
func calculatedAnew(_ project: Project, from shown: Project? = nil, needed: Set<UUID> = []) throws -> Shown {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("desde-cero-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    try JSONEncoder().encode(Request(project: project, shown: shown, needed: needed)).write(to: file)
    let process = Process()
    process.executableURL = Bundle.main.executableURL
    process.environment = ProcessInfo.processInfo.environment.merging(["OTRIFORM_ANEW": file.path]) { $1 }
    try process.run()
    process.waitUntilExit()
    precondition(process.terminationStatus == 0, "El cálculo desde cero terminó con el código \(process.terminationStatus).")
    let answer = try JSONDecoder().decode(Answer.self, from: Data(contentsOf: file))
    if let refusal = answer.refusal { throw CADFailure.message(refusal) }
    return answer.shown!
}

/// The other side of `calculatedAnew`. True in the process that is only for that.
func answeredAnew() throws -> Bool {
    guard let path = ProcessInfo.processInfo.environment["OTRIFORM_ANEW"] else { return false }
    let file = URL(fileURLWithPath: path), request = try JSONDecoder().decode(Request.self, from: Data(contentsOf: file))
    var answer = Answer()
    do {
        let result = try Kernel.regenerate(request.project, from: request.shown, needed: request.needed)
        answer.shown = Shown("", project: result.project, bodies: result.bodies, stops: result.stops)
    } catch { answer.refusal = error.localizedDescription }
    try JSONEncoder().encode(answer).write(to: file)
    return true
}

/// The first thing that is not the same, or nil.
func difference(_ a: Shown, _ b: Shown) throws -> String? {
    func json(_ feature: Feature) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(feature), as: UTF8.self)
    }
    let titles = Dictionary(uniqueKeysWithValues: a.project.features.map { ($0.id, $0.title) })
    for (one, other) in zip(a.project.features, b.project.features) where try json(one) != json(other) {
        return "el paso «\(one.title)»: \(try json(one).prefix(400)) ≠ \(try json(other).prefix(400))"
    }
    guard a.project.features.count == b.project.features.count else { return "\(a.project.features.count) pasos ≠ \(b.project.features.count)" }
    guard a.stops == b.stops else {
        func list(_ stops: [UUID: String]) -> String { stops.map { "\(titles[$0] ?? "?"): \($1)" }.sorted().joined(separator: ", ") }
        return "detenidos [\(list(a.stops))] ≠ [\(list(b.stops))]"
    }
    guard a.parts.map(\.id) == b.parts.map(\.id) else {
        return "cuerpos \(a.parts.map { titles[$0.id] ?? "?" }) ≠ \(b.parts.map { titles[$0.id] ?? "?" })"
    }
    for (one, other) in zip(a.parts, b.parts) {
        let title = titles[one.id] ?? "?"
        guard abs(one.volume - other.volume) <= 1e-9 * abs(other.volume) else { return "\(title): \(one.volume) mm³ ≠ \(other.volume) mm³" }
        guard distance(one.centroid, other.centroid) < 1e-7 else { return "\(title): centro \(one.centroid) ≠ \(other.centroid)" }
        for (x, y) in [(one.finish, other.finish), (one.material, other.material), (one.motion, other.motion)] where x != y { return "\(title): \(x) ≠ \(y)" }
        for (what, x, y) in [("cara", one.faces, other.faces), ("arista", one.edges, other.edges)] {
            guard x.count == y.count else { return "\(title): \(x.count) × \(what) ≠ \(y.count)" }
            for (number, piece) in x {
                guard let same = y[number], piece.points == same.points, distance(piece.low, same.low) < 1e-4, distance(piece.high, same.high) < 1e-4
                else { return "\(title): la \(what) \(number) es otra" }
            }
        }
        guard one.mesh == other.mesh else { return "\(title): la malla no es igual hasta el último bit" }
    }
    return nil
}

// MARK: - Two designs

private typealias Measures = [String: Double]

/// Every measure belongs to a single step, so a change of one measure is one edit. `pick` is the face or edge in the first design.
private struct Step {
    let name: String
    let operation: (Measures) -> Operation
    init(_ name: String, _ operation: @escaping (Measures) -> Operation) { (self.name, self.operation) = (name, operation) }
    var id: UUID { Self.id(name) }
    static func id(_ name: String) -> UUID { UUID(derivedFrom: "azar/" + name) }
}

private func on(_ kind: DetailKind, _ body: String, edge: UInt32 = 0, face: UInt32 = 0, _ size: Double) -> Operation {
    .detail(Step.id(body), Detail(kind: kind, face: face, edge: edge), size)
}

private struct Design {
    let measures: Measures
    let steps: [Step]
    /// Other measures are any number near the first one.
    var choices: [String: [Double]] = [:]
    /// Measures that make sense below zero.
    var signed: Set<String> = []
}

private let drone = Design(measures: [
    "ancho": 60, "largo": 80, "chaflán": 15, "punto": 0, "grueso": 6, "r esquina": 3, "u central": 0, "d central": 8,
    "u rejilla": 0, "paso": 30, "d rejilla": 4, "a bolsa": 20, "l bolsa": 14, "x bolsa": -10, "y bolsa": 20, "z bolsa": 3, "frente": 1,
    "marca": 8, "x marca": 0, "relieve": 4, "l larguero": 90, "a larguero": 8, "x larguero": -45, "y larguero": -30, "z larguero": 4, "r larguero": 1,
    "a cuchilla": 3, "x cuchilla": -20, "y cuchilla": -20, "ranuras": 3, "paso ranuras": 10, "r ranurado": 1,
    "raíz": 14, "extremo": 8, "brazo": 70, "r brazo": 1.5, "punta": 0.5, "alargado": 1, "x brazo": 100, "giro": 90, "espejo": -40,
    "r motor": 15, "h motor": 12, "pared": 2, "x motor": 200, "r base": 1, "z cable": 8, "d cable": 4, "y motor": 60, "labio": 3,
    "l caja": 50, "h caja": 20, "r caja": 2, "pared caja": 1.2, "a mordida": 8, "h mordida": 8, "z mordida": 6, "x caja": 300, "canto caja": 1,
], steps: [
    Step("Perfil") { m in
        let w = m["ancho"]! / 2, l = m["largo"]! / 2, c = m["chaflán"]!
        let points: [SIMD2<Double>] = [[c - w, -l], [w - c, -l], [w, c - l], [w, l - c], [w - c, l], [0, l + 5], [c - w, l], [-w, l - c], [-w, c - l]]
        var vertices = points.enumerated().map { SketchVertex(id: Step.id("P\($0)"), position: $1) }
        // 0 without the point in the middle, 1 with it, 2 without that and without a corner.
        if m["punto"] == 2 { vertices.remove(at: 7) }
        if m["punto"] != 1 { vertices.remove(at: 5) }
        return .polygon(PolygonSketch(vertices: vertices))
    },
    Step("Placa") { .extrude(Step.id("Perfil"), $0["grueso"]!) },
    Step("Esquina") { on(.fillet, "Placa", edge: 5, $0["r esquina"]!) },
    Step("Central") { .hole(Step.id("Esquina"), .xy, $0["u central"]!, 0, $0["d central"]!) },
    Step("Rejilla") { .drill(Step.id("Central"), Drilling(u: $0["u rejilla"]!, diameter: $0["d rejilla"]!, countersink: 6, pitchU: $0["paso"]!, pitchV: $0["paso"]!)) },
    Step("Bolsa") { .box($0["a bolsa"]!, $0["l bolsa"]!, 20) },
    Step("Bolsa colocada") { .transform(Step.id("Bolsa"), Placement(x: $0["x bolsa"]!, y: $0["y bolsa"]!, z: $0["z bolsa"]!)) },
    Step("Bolsillo") { _ in .cut(Step.id("Rejilla"), Step.id("Bolsa colocada")) },
    Step("Frente") { on(.chamfer, "Bolsillo", edge: 21, $0["frente"]!) },
    Step("Boceto de tapa") { m in
        let x = m["x marca"]!, s = m["marca"]!
        let vertices = ([[x, -10], [x + s, -10], [x, s - 10]] as [SIMD2<Double>]).enumerated().map { SketchVertex(id: Step.id("T\($0)"), position: $1) }
        return .polygon(PolygonSketch(support: SketchSupport(body: Step.id("Frente"), face: 5), vertices: vertices))
    },
    Step("Relieve") { .relief(Step.id("Boceto de tapa"), $0["relieve"]!, false) },
    Step("Barra") { .box($0["l larguero"]!, $0["a larguero"]!, 4) },
    Step("Larguero") { .transform(Step.id("Barra"), Placement(x: $0["x larguero"]!, y: $0["y larguero"]!, z: $0["z larguero"]!)) },
    Step("Unión") { _ in .fuse(Step.id("Relieve"), Step.id("Larguero")) },
    Step("Canto del larguero") { on(.fillet, "Unión", edge: 32, $0["r larguero"]!) },
    Step("Hoja") { .box($0["a cuchilla"]!, 6, 30) },
    Step("Cuchilla") { .transform(Step.id("Hoja"), Placement(x: $0["x cuchilla"]!, y: $0["y cuchilla"]!, z: -5)) },
    Step("Ranuras") {
        .pattern(Step.id("Canto del larguero"), Step.id("Cuchilla"), Repetition(count: Int($0["ranuras"]!), step: Placement(x: $0["paso ranuras"]!), subtract: true))
    },
    Step("Canto ranurado") { on(.fillet, "Ranuras", edge: 26, $0["r ranurado"]!) },
    Step("Raíz") { .sketch(.xy, false, 0, 0, $0["raíz"]!, 10) },
    Step("Extremo") { .sketch(.xy, false, 0, 0, $0["extremo"]!, 6) },
    Step("Brazo") { .loft(Step.id("Raíz"), Step.id("Extremo"), $0["brazo"]!) },
    Step("Canto del brazo") { on(.fillet, "Brazo", edge: 6, $0["r brazo"]!) },
    Step("Punta") { on(.chamfer, "Canto del brazo", face: 5, $0["punta"]!) },
    Step("Alargado") { .press(Step.id("Punta"), 4, $0["alargado"]!) },
    Step("Brazo colocado") { .transform(Step.id("Alargado"), Placement(x: $0["x brazo"]!, axis: .y, degrees: 90)) },
    Step("Brazo 2") { .transform(Step.id("Brazo colocado"), Placement(y: 60, degrees: $0["giro"]!, copy: true)) },
    Step("Brazo 3") { .mirror(Step.id("Brazo colocado"), .yz, $0["espejo"]!) },
    Step("Motor") { .cylinder($0["r motor"]!, $0["h motor"]!) },
    Step("Cazoleta") { on(.shell, "Motor", face: 2, $0["pared"]!) },
    Step("Motor colocado") { .transform(Step.id("Cazoleta"), Placement(x: $0["x motor"]!)) },
    Step("Base redonda") { on(.fillet, "Motor colocado", edge: 3, $0["r base"]!) },
    Step("Cable") { .hole(Step.id("Base redonda"), .xz, 200, $0["z cable"]!, $0["d cable"]!) },
    Step("Motor 2") { .transform(Step.id("Cable"), Placement(y: $0["y motor"]!, copy: true)) },
    Step("Motor 3") { _ in .mirror(Step.id("Cable"), .xz, -40) },
    Step("Labio") { .press(Step.id("Motor 2"), 3, $0["labio"]!) },
    Step("Caja") { .box($0["l caja"]!, 30, $0["h caja"]!) },
    Step("Canto de caja") { on(.fillet, "Caja", edge: 1, $0["r caja"]!) },
    Step("Caja hueca") { on(.shell, "Canto de caja", face: 7, $0["pared caja"]!) },
    Step("Mordida") { .box($0["a mordida"]!, 30, $0["h mordida"]!) },
    Step("Mordida colocada") { .transform(Step.id("Mordida"), Placement(x: 10, y: -5, z: $0["z mordida"]!)) },
    Step("Caja abierta") { _ in .cut(Step.id("Caja hueca"), Step.id("Mordida colocada")) },
    Step("Caja colocada") { .transform(Step.id("Caja abierta"), Placement(x: $0["x caja"]!)) },
    Step("Borde de caja") { on(.chamfer, "Caja colocada", edge: 3, $0["canto caja"]!) },
], choices: ["punto": [0, 1, 2], "ranuras": [2, 3, 4, 5, 6], "giro": [0, 30, 45, 90, 180]],
   signed: ["u central", "u rejilla", "x bolsa", "y bolsa", "z bolsa", "x marca", "x larguero", "y larguero", "z larguero", "x cuchilla", "y cuchilla",
            "x brazo", "espejo", "x motor", "y motor", "z mordida", "x caja"])

private func gear(_ teeth: String, _ bore: String) -> (Measures) -> Operation {
    { .gear(SpurGear(teeth: Int($0[teeth]!), bore: $0[bore]!)) }
}

private let train = Design(measures: [
    "dientes 1": 18, "dientes 2": 24, "dientes 3": 20, "eje 1": 6, "eje 2": 6, "eje 3": 6, "ángulo": 35, "bisel": 0.5, "x agujero": 55.5, "d agujero": 3,
    "z copia": 30, "canto": 0.5, "eje rodamiento": 8, "y rodamiento": 40,
], steps: [
    Step("Rueda 1", gear("dientes 1", "eje 1")),
    Step("Rueda 2", gear("dientes 2", "eje 2")),
    Step("Par 1") { _ in .transmission(Step.id("Rueda 1"), Step.id("Rueda 2"), 0) },
    Step("Rueda 3", gear("dientes 3", "eje 3")),
    Step("Par 2") { .transmission(Step.id("Par 1"), Step.id("Rueda 3"), $0["ángulo"]!) },
    Step("Bisel") { on(.chamfer, "Par 2", edge: 363, $0["bisel"]!) },
    Step("Agujero") { .hole(Step.id("Bisel"), .xy, $0["x agujero"]!, 24, $0["d agujero"]!) },
    Step("Copia") { .transform(Step.id("Agujero"), Placement(z: $0["z copia"]!, copy: true)) },
    Step("Canto") { on(.fillet, "Copia", edge: 3, $0["canto"]!) },
    Step("Rodamiento") { .bearing(Bearing(bore: $0["eje rodamiento"]!)) },
    Step("Rodamiento colocado") { .transform(Step.id("Rodamiento"), Placement(y: $0["y rodamiento"]!)) },
], choices: ["dientes 1": [18, 19, 24, 30], "dientes 2": [18, 24, 25, 32], "dientes 3": [18, 20, 21, 28], "eje 1": [0, 4, 6, 8], "eje 2": [0, 4, 6, 8],
             "eje 3": [0, 4, 6, 8]],
   signed: ["ángulo", "x agujero", "z copia", "y rodamiento"])

// MARK: - The edits

struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// An edit that the application did not accept.
private struct Refusal {
    let label: String, project: Project, shown: Project, step: UUID, message: String
}

@MainActor
private final class Player {
    let design: Design, name: String, folder: URL
    var store = Workspace()
    var dice: Dice
    var measures: Measures
    /// What undo and redo have to bring back.
    var past: [(Measures, Shown)] = [], future: [(Measures, Shown)] = []
    var states: [Shown] = [], previews: [(shown: Shown, from: Project, step: UUID)] = [], refusals: [Refusal] = [], failures: [String] = []
    var stopped = 0, applied = 0

    init(_ name: String, _ design: Design, seed: UInt64, folder: URL) {
        (self.name, self.design, self.folder, dice, measures) = (name, design, folder, Dice(state: seed), design.measures)
    }

    func settle() async throws { while store.busy { try await Task.sleep(for: .milliseconds(1)) } }
    func now(_ label: String) -> Shown { Shown("\(name) · \(label)", store) }
    func expect(_ what: String, _ a: Shown, is b: Shown) throws {
        if let wrong = try difference(a, b) { failures.append("\(a.label), \(what): \(wrong)") }
    }

    func start() async throws {
        let file = folder.appendingPathComponent(name + "-0.otriform")
        let project = Project(features: design.steps.map { Feature(id: $0.id, operation: $0.operation(design.measures), name: $0.name) })
        try JSONEncoder().encode(project).write(to: file)
        try await open(file)
        precondition(store.issue == nil && store.stops.isEmpty, "\(name): \(store.issue ?? "\(store.stops)")")
        states.append(now("al abrir"))
    }

    func open(_ file: URL) async throws {
        store.issue = nil
        store.open(from: file)
        try await settle()
        (past, future) = ([], [])
    }

    /// Another value for a measure, and the step it belongs to with the reference it has now.
    func change() -> (label: String, measures: Measures, feature: Feature) {
        while true {
            let key = design.measures.keys.sorted().randomElement(using: &dice)!, first = design.measures[key]!
            var next = measures
            if let choices = design.choices[key] {
                next[key] = choices.randomElement(using: &dice)!
            } else {
                let reach = max(abs(first), 4) * (Bool.random(using: &dice) ? 0.3 : 1.5)
                let value = ((first + Double.random(in: -reach...reach, using: &dice)) * 8).rounded() / 8
                next[key] = design.signed.contains(key) ? value : max(0.25, value)
            }
            guard let step = design.steps.first(where: { $0.operation(next) != $0.operation(measures) }) else { continue }
            var feature = store.project.features.first { $0.id == step.id }!
            let selection = feature.operation.selection
            feature.operation = step.operation(next)
            feature.operation.selection = selection
            return ("\(key) \(measures[key]!) → \(next[key]!)", next, feature)
        }
    }

    /// After something that could change the document. `next` are the measures if it did.
    func record(_ label: String, _ next: Measures, _ before: Shown, revision: Int) throws {
        let after = now(label)
        if store.revision == revision {
            try expect("rechazado", after, is: before)
            return
        }
        past.append((measures, before))
        if past.count > 20 { past.removeFirst() }
        future = []
        measures = next
        states.append(after)
        applied += 1
        stopped += store.stops.isEmpty ? 0 : 1
    }

    func apply(_ label: String, _ feature: Feature, _ next: Measures) async throws {
        let before = now(label), revision = store.revision
        store.issue = nil
        store.apply(feature)
        try await settle()
        if let issue = store.issue {
            var project = before.project
            project.features[project.features.firstIndex { $0.id == feature.id }!] = feature
            refusals.append(Refusal(label: before.label, project: project, shown: before.project, step: feature.id, message: issue))
        }
        try record(label, next, before, revision: revision)
        // A stop, or a material that comes from above, must not stay when its cause goes.
        if store.revision != revision, store.stops.isEmpty != before.stops.isEmpty || feature.material != before.project.features.first(where: { $0.id == feature.id })?.material {
            try await history(back: true)
            try await history(back: false)
        }
    }

    func edit() async throws {
        let (label, next, feature) = change()
        try await apply(label, feature, next)
    }

    func dress(_ step: String? = nil) async throws {
        var feature = store.project.features.first { $0.name == step } ?? store.project.features.randomElement(using: &dice)!
        if step != nil { feature.material = PhysicalMaterial(name: "Acero", density: 7.85, youngModulus: 200) }
        else { feature.finish = [.copper, .jade, .blue].randomElement(using: &dice)! }
        try await apply("\(step == nil ? "acabado" : "material") de \(feature.title)", feature, measures)
    }

    func history(back: Bool) async throws {
        guard let (then, expected) = back ? past.last : future.last else { return }
        let current = (measures, now(back ? "deshacer" : "rehacer"))
        store.moveHistory(back: back)
        try await settle()
        if back { past.removeLast(); future.append(current) } else { future.removeLast(); past.append(current) }
        measures = then
        try expect("vuelve a «\(expected.label)»", now(back ? "deshacer" : "rehacer"), is: expected)
    }

    func previewAndCancel() async throws {
        let (label, _, feature) = change(), before = now("vista previa de " + label)
        store.issue = nil
        store.previewFeature(feature)
        try await settle()
        if let bodies = store.featurePreview {
            var project = before.project
            project.features[project.features.firstIndex { $0.id == feature.id }!] = feature
            previews.append((Shown(before.label, project: project, bodies: bodies, stops: [:]), before.project, feature.id))
        }
        store.clearFeaturePreview()
        try expect("cancelada", now("vista previa de " + label), is: before)
    }

    func propose(_ step: String, _ parameter: String, _ key: String, approve: Bool) async throws {
        var next = measures
        next[key] = design.choices[key]?.randomElement(using: &dice) ?? measures[key]! + Double(Int.random(in: 1...6, using: &dice)) / 4
        let label = "propuesta \(approve ? "aprobada" : "rechazada"), \(key) \(measures[key]!) → \(next[key]!)", before = now(label), revision = store.revision
        let operation = try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject:
            ["type": "set_parameter", "featureId": Step.id(step).uuidString, "parameter": parameter, "valueMm": next[key]!]))
        store.issue = nil
        do { store.resolveChat(try await store.proposeChat([operation], from: store.chatSnapshot).plan.id, approve: approve) } catch {}
        try await settle()
        try record(label, next, before, revision: revision)
        if store.hasProposal || (!approve && store.revision != revision) { failures.append(before.label + ": queda pendiente") }
    }

    /// Saved, opened by someone else and saved again.
    func save(_ file: URL) async throws {
        store.save(to: file)
        try await settle()
        let data = try Data(contentsOf: file), other = Workspace(), copy = file.appendingPathExtension("bis")
        other.open(from: file)
        while other.busy { try await Task.sleep(for: .milliseconds(1)) }
        try expect("al reabrir", Shown("\(name) · guardado", other), is: now("guardado"))
        other.save(to: copy)
        while other.busy { try await Task.sleep(for: .milliseconds(1)) }
        if try other.issue != nil || Data(contentsOf: copy) != data { failures.append("\(name): guardar dos veces no da los mismos bytes") }
    }

    /// All of it once more, from nothing.
    func compare() throws {
        for state in states { try expect("calculado desde cero", state, is: calculatedAnew(state.project)) }
        for (shown, from, step) in previews {
            let anew = try calculatedAnew(shown.project, from: from, needed: [step])
            // A preview only gives bodies.
            if shown.parts.isEmpty { failures.append(shown.label + ": sin cuerpos") }
            try expect("vista previa", Shown(shown.label, shown.parts, of: anew), is: anew)
        }
        for refusal in refusals {
            do {
                _ = try calculatedAnew(refusal.project, from: refusal.shown, needed: [refusal.step])
                failures.append("\(refusal.label): se rechaza con «\(refusal.message)» y desde cero no")
            } catch {
                if error.localizedDescription != refusal.message { failures.append("\(refusal.label): «\(refusal.message)» ≠ «\(error.localizedDescription)»") }
            }
        }
    }
}

/// `OTRIFORM_RANDOM="seed rounds"` plays another and longer series.
@MainActor
func checkRandomEdits() async throws {
    let asked = (ProcessInfo.processInfo.environment["OTRIFORM_RANDOM"] ?? "").split(separator: " ").compactMap { UInt64($0) }
    let seed = asked.first ?? 11, rounds = asked.count > 1 ? Int(asked[1]) : 1
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("azar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let one = Player("dron", drone, seed: seed, folder: folder), two = Player("engranajes", train, seed: seed &+ 1, folder: folder)
    for player in [one, two] { try await player.start() }
    for round in 0..<rounds {
        for (player, step, parameter, key) in [(one, "Placa", "height", "grueso"), (two, "Canto", "radius", "canto")] {
            for _ in 0..<(player === one ? 5 : 2) { try await player.edit() }
            try await player.previewAndCancel()
            try await player.history(back: true)
            try await player.propose(step, parameter, key, approve: false)
            try await player.history(back: false)
            try await player.dress(player === one ? "Placa" : "Rueda 3")
            try await player.propose(step, parameter, key, approve: true)
            for _ in 0..<(player === one ? 3 : 1) { try await player.edit() }
            try await player.dress()
            for _ in 0..<2 { try await player.history(back: true) }
            try await player.edit()
        }
        // One window goes to the other document and comes back.
        let file = folder.appendingPathComponent("dron-\(round).otriform"), other = folder.appendingPathComponent("engranajes-\(round).otriform")
        try await one.save(file)
        try await two.save(other)
        let left = one.now("antes de abrir otro")
        try await one.open(other)
        try one.expect("otro documento en la misma ventana", one.now("engranajes"), is: two.now("engranajes"))
        try await one.open(file)
        try one.expect("al volver", one.now("dron"), is: left)
        try await one.edit()
    }
    for player in [one, two] { try player.compare() }
    let failures = one.failures + two.failures
    if !failures.isEmpty { FileHandle.standardError.write(Data(("\nEdiciones al azar, semilla \(seed), \(failures.count) fallos:\n" + failures.joined(separator: "\n") + "\n").utf8)) }
    precondition(failures.isEmpty, "\(failures.count) random edits failed.")
    print("Random edits, seed \(seed): \(one.applied + two.applied) applied, \(one.stopped + two.stopped) with stopped steps, "
        + "\(one.refusals.count + two.refusals.count) refused, all as calculated from nothing.")
}
