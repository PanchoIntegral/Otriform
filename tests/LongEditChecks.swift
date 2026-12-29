import Foundation
import OtriformEngine

// Long series of edits of any kind on any document, by hand:
//   OTRIFORM_LONG="seed edits document.otriform" workspace-check
// Two windows start with the same document and take turns, while the memory for what is kept changes. Every state has to look as if it had
// been calculated in a process of its own, and undo and redo have to bring back the one there was.

@MainActor
private final class Window {
    let name: String
    let store = Workspace()
    var past: [Shown] = [], future: [Shown] = [], states: [Shown] = [], failures: [String] = []
    var refused: [(shown: Shown, next: Project, step: UUID, message: String)] = []
    var previews: [(shown: Shown, next: Project, step: UUID)] = []
    var count: [String: Int] = [:]
    init(_ name: String) { self.name = name }

    func settle() async throws { while store.busy { try await Task.sleep(for: .milliseconds(1)) } }
    func now(_ label: String) -> Shown { Shown("\(name) \(states.count) · \(label)", store) }
    func expect(_ a: Shown, _ b: Shown) throws { if let wrong = try difference(a, b) { failures.append("\(a.label), y no «\(b.label)»: \(wrong)") } }

    /// Does something that may change the document. `next` is what it should become, when that is known.
    func perform(_ kind: String, _ label: String, _ next: (Project, UUID)? = nil, _ action: () -> Void) async throws {
        let before = now("antes de " + label), revision = store.revision
        store.issue = nil
        action()
        try await settle()
        if store.revision == revision {
            count[kind + " rechazado", default: 0] += 1
            try expect(now(label), before)
            if let next, let issue = store.issue { refused.append((before, next.0, next.1, issue)) }
            return
        }
        count[kind, default: 0] += 1
        if let issue = store.issue { failures.append("\(name), \(label): cambia con el aviso «\(issue)»") }
        past = (past + [before]).suffix(20)
        future = []
        states.append(now(label))
        if !store.stops.isEmpty { count["con pasos detenidos", default: 0] += 1 }
        if !before.stops.isEmpty, store.stops.count < before.stops.count { count["que reactivan un paso", default: 0] += 1 }
    }

    func apply(_ kind: String, _ feature: Feature, solo: Bool = true) async throws {
        store.soloStep = solo ? feature.id : nil
        var next = store.project
        if let i = next.features.firstIndex(where: { $0.id == feature.id }) { next.features[i] = feature } else { next.features.append(feature) }
        try await perform(kind, "\(kind) en «\(feature.title)»", solo ? (next, feature.id) : nil) { store.apply(feature) }
    }

    func history(back: Bool) async throws {
        guard let wanted = back ? past.last : future.last else { return }
        let current = now("historial")
        store.moveHistory(back: back)
        try await settle()
        if back { past.removeLast(); future.append(current) } else { future.removeLast(); past.append(current) }
        count[back ? "deshacer" : "rehacer", default: 0] += 1
        try expect(now(back ? "deshacer" : "rehacer"), wanted)
    }

    func preview(_ feature: Feature) async throws {
        let before = now("vista previa")
        store.soloStep = feature.id
        store.issue = nil
        store.previewFeature(feature)
        try await settle()
        if let bodies = store.featurePreview {
            var next = before.project
            next.features[next.features.firstIndex { $0.id == feature.id }!] = feature
            previews.append((Shown("vista previa de \(feature.title)", project: next, bodies: bodies, stops: [:]), before.project, feature.id))
        }
        count["vista previa", default: 0] += 1
        store.clearFeaturePreview()
        try expect(now("vista previa cancelada"), before)
    }

    func compare() throws {
        for state in states { try expect(state, calculatedAnew(state.project)) }
        for (shown, from, step) in previews {
            let anew = try calculatedAnew(shown.project, from: from, needed: [step])
            try expect(Shown(shown.label, shown.parts, of: anew), anew)
        }
        for (shown, next, step, message) in refused {
            do {
                _ = try calculatedAnew(next, from: shown.project, needed: [step])
                failures.append("\(shown.label): se rechaza con «\(message)» y desde cero no")
            } catch where error.localizedDescription != message { failures.append("\(shown.label): «\(message)» ≠ «\(error.localizedDescription)»") } catch {}
        }
    }
}

/// The same operation with another number in it, or nil.
private func changed(_ operation: Operation, _ dice: inout Dice) throws -> Operation? {
    var paths: [[Any]] = []
    let root = try JSONSerialization.jsonObject(with: JSONEncoder().encode(operation))
    func visit(_ value: Any, _ path: [Any]) {
        if let object = value as? [String: Any] {
            for key in object.keys.sorted() where !["face", "edge", "faceReference", "edgeReference", "reference"].contains(key) { visit(object[key]!, path + [key]) }
        } else if let list = value as? [Any] {
            for (i, item) in list.enumerated() { visit(item, path + [i]) }
        } else if value is NSNumber { paths.append(path) }
    }
    visit(root, [])
    guard let path = paths.randomElement(using: &dice) else { return nil }
    let push = Double.random(in: -1...1, using: &dice), wide = Bool.random(using: &dice)
    func replaced(_ value: Any, _ path: ArraySlice<Any>, whole: Bool) -> Any {
        guard let key = path.first else {
            let number = value as! NSNumber
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return !number.boolValue }
            let new = number.doubleValue + push * max(abs(number.doubleValue), 4) * (wide ? 1 : 0.2)
            return whole ? new.rounded(.awayFromZero) : (new * 16).rounded() / 16
        }
        if var object = value as? [String: Any] { object[key as! String] = replaced(object[key as! String]!, path.dropFirst(), whole: whole); return object }
        var list = value as! [Any]
        list[key as! Int] = replaced(list[key as! Int], path.dropFirst(), whole: whole)
        return list
    }
    for whole in [false, true] {
        let data = try JSONSerialization.data(withJSONObject: replaced(root, path[...], whole: whole))
        if let result = try? JSONDecoder().decode(Operation.self, from: data), result != operation { return result }
    }
    return nil
}

@MainActor
private func edit(_ window: Window, _ dice: inout Dice) async throws {
    let store = window.store, features = store.project.features
    // Every step has been removed.
    guard let some = features.randomElement(using: &dice) else { return try await window.history(back: true) }
    let body = store.bodies.randomElement(using: &dice)
    func size(_ range: ClosedRange<Double>) -> Double { (Double.random(in: range, using: &dice) * 16).rounded() / 16 }
    switch Int.random(in: 0..<100, using: &dice) {
    case 0..<30:
        guard let operation = try changed(some.operation, &dice) else { return }
        var feature = some
        feature.operation = operation
        try await window.apply("medida", feature)
    case 30..<44: try await window.history(back: true)
    case 44..<52: try await window.history(back: false)
    case 52..<57:
        guard let operation = try changed(some.operation, &dice) else { return }
        var feature = some
        feature.operation = operation
        try await window.preview(feature)
    case 57..<62: try await window.perform("quitar", "quitar «\(some.title)»") { store.remove(some.id) }
    case 62..<67:
        let i = features.firstIndex { $0.id == some.id }!, name = "Nombre \(window.states.count)"
        try await window.perform("renombrar", "renombrar «\(some.title)»") { store.organize { $0.features[i].name = name } }
    case 67..<73:
        var feature = some
        if Bool.random(using: &dice) { feature.finish = Finish.allCases.randomElement(using: &dice) } else { feature.material = [nil, PhysicalMaterial(name: "Acero", density: 7.85), PhysicalMaterial(name: "PLA", density: 1.24)].randomElement(using: &dice)! }
        feature.name = Bool.random(using: &dice) ? some.name : "Otro \(window.states.count)"
        try await window.apply("acabado o material", feature)
    case 73..<86 where store.stops.values.contains { $0.cause == .lost || $0.cause == .ambiguous }:
        var feature = features.first { store.stops[$0.id].map { $0.cause == .lost || $0.cause == .ambiguous } ?? false }!
        guard var selection = feature.operation.selection, let base = store.bodies.first(where: { $0.id == selection.body }) else { return }
        if selection.edge != 0 { selection.edge = Set(base.outlines.map(\.face)).sorted().randomElement(using: &dice)! }
        else { selection.face = Set(base.vertices.map(\.face)).sorted().randomElement(using: &dice)! + 1 }
        (selection.faceReference, selection.edgeReference) = (nil, nil)
        feature.operation.selection = selection
        try await window.apply("reparar", feature)
    case 73..<79:
        guard let body, features.count < 90 else { return }
        // On all the equal pieces, if there are others.
        let edge = Set(body.outlines.map(\.face)).sorted().randomElement(using: &dice)!, kind = [DetailKind.fillet, .chamfer].randomElement(using: &dice)!
        let feature = Feature(operation: .detail(body.id, Detail(kind: kind, face: 0, edge: edge), size(0.25...1.5)))
        try await window.apply(store.reach(of: feature) == nil ? "canto" : "canto en copias enlazadas", feature, solo: false)
    case 79..<84:
        guard let body, features.count < 90 else { return }
        let u = size(Double(body.minimum.x)...Double(body.maximum.x)), v = size(Double(body.minimum.y)...Double(body.maximum.y))
        let feature = Feature(operation: .hole(body.id, .xy, u, v, size(0.5...4)))
        try await window.apply(store.reach(of: feature) == nil ? "agujero" : "agujero en copias enlazadas", feature, solo: false)
    case 84..<88:
        guard let body, features.count < 90 else { return }
        try await window.apply("copia", Feature(operation: .transform(body.id, Placement(x: size(-90...90), y: size(-90...90), degrees: size(0...90), copy: true))))
    case 88..<95:
        guard let body, features.count < 90 else { return }
        let face = Set(body.vertices.map(\.face)).sorted().randomElement(using: &dice)! + 1, s = size(0.5...3)
        let points = ([[-s, -s], [s, -s], [s, s], [-s, s]] as [SIMD2<Double>]).map { SketchVertex(id: UUID(derivedFrom: "\($0) \(window.states.count)"), position: $0) }
        let sketch = Feature(operation: .polygon(PolygonSketch(support: SketchSupport(body: body.id, face: face), vertices: points)))
        try await window.apply("boceto en una cara", sketch)
        if store.project.features.contains(where: { $0.id == sketch.id }) {
            try await window.apply("relieve", Feature(operation: .relief(sketch.id, size(0.5...3), Bool.random(using: &dice))))
        }
    default:
        // Seldom enough room for everything, so that some steps are made again before others that are not.
        let limit = [0, 1, 4, 16, 256, 256].randomElement(using: &dice)! * 1024 * 1024
        Kernel.queue.sync { Kernel.keptLimit = limit }
        window.count["cambio de límite", default: 0] += 1
    }
}

/// False when nobody asked for it.
@MainActor
func runLongEdits() async throws -> Bool {
    let words = (ProcessInfo.processInfo.environment["OTRIFORM_LONG"] ?? "").split(separator: " ", maxSplits: 2).map(String.init)
    guard words.count == 3, let seed = UInt64(words[0]), let edits = Int(words[1]) else { return false }
    let file = URL(fileURLWithPath: words[2]), windows = [Window("A"), Window("B")]
    var dice = Dice(state: seed)
    for window in windows {
        window.store.open(from: file)
        try await window.settle()
        precondition(window.store.issue == nil, window.store.issue ?? "")
        window.states.append(window.now("al abrir"))
    }
    for _ in 0..<edits { try await edit(windows.randomElement(using: &dice)!, &dice) }
    let saved = FileManager.default.temporaryDirectory.appendingPathComponent("largo-\(UUID().uuidString).otriform")
    defer { try? FileManager.default.removeItem(at: saved) }
    for window in windows {
        window.store.save(to: saved)
        try await window.settle()
        let other = Window(window.name + " reabierto")
        other.store.open(from: saved)
        try await other.settle()
        try window.expect(other.now("reabrir"), window.now("al guardar"))
        try window.compare()
    }
    let failures = windows.flatMap(\.failures), count = windows.reduce(into: [:]) { $0.merge($1.count, uniquingKeysWith: +) }
    print("\(file.lastPathComponent), semilla \(seed): \(windows.reduce(0) { $0 + $1.states.count }) estados, \(windows.reduce(0) { $0 + $1.refused.count }) rechazos y "
        + "\(windows.reduce(0) { $0 + $1.previews.count }) vistas previas comparados; \(failures.count) fallos. " + count.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    for failure in failures { print("  " + failure.prefix(700)) }
    precondition(failures.isEmpty, "\(failures.count) long edit checks failed.")
    return true
}
