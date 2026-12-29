import Foundation
import OtriformEngine

// What a user does around a stopped step, a refused edit or a second window, with what `Kernel` keeps between edits.

@MainActor
private final class Desk {
    let store = Workspace(), name: String
    var states: [Shown] = [], failures: [String] = []
    init(_ name: String) { self.name = name }
    func settle() async throws { while store.busy { try await Task.sleep(for: .milliseconds(1)) } }
    func check(_ ok: Bool, _ what: String) { if !ok { failures.append("\(name): \(what)") } }
    func note(_ label: String) { states.append(Shown("\(name), \(label)", store)) }
    /// Does something and gives the steps it made again.
    func made(_ label: String, _ action: () -> Void) async throws -> Set<UUID> {
        Kernel.queue.sync {}
        store.issue = nil
        action()
        try await settle()
        note(label)
        return Kernel.queue.sync { Set(Kernel.made) }
    }
    func apply(_ label: String, _ feature: Feature) async throws -> Set<UUID> {
        store.soloStep = feature.id
        return try await made(label) { store.apply(feature) }
    }
    func build(_ steps: [Feature]) async throws {
        for step in steps { _ = try await apply(step.title, step); check(store.issue == nil && store.stops.isEmpty, "\(step.title): \(store.issue ?? "\(store.stops)")") }
    }
    func compare() throws { for state in states { if let wrong = try difference(state, calculatedAnew(state.project)) { failures.append("\(state.label), desde cero: \(wrong)") } } }
}

/// A plate with a hole, a chamfer on its rim, a copy of it, and a cylinder on its own.
private struct Plate {
    let block = Feature(operation: .box(40, 30, 10), name: "Placa"), bar = Feature(operation: .cylinder(5, 10), name: "Barra")
    let hole, bevel, copy: Feature
    init() {
        hole = Feature(operation: .hole(block.id, .xy, 20, 15, 10), name: "Agujero")
        let rim = EdgeReference(sides: [[FaceName(step: block.id, key: "nbox2")], [FaceName(step: hole.id, key: "n3")]], parts: 1, ends: [])
        bevel = Feature(operation: .detail(hole.id, Detail(kind: .chamfer, face: 0, edge: 1, edgeReference: rim), 1), name: "Chaflán")
        copy = Feature(operation: .transform(bevel.id, Placement(y: 60, copy: true)), name: "Copia")
    }
    var steps: [Feature] { [block, bar, hole, bevel, copy] }
}

@MainActor
func checkReuseCases() async throws {
    var failures: [String] = []
    for check in [checkReturn, checkRefusedThenGood, checkPreviewThenUndo, checkRename, checkRoom, checkSharedSurface] {
        let desk = try await check()
        try desk.compare()
        failures += desk.failures
    }
    failures += try await checkSameDocument()
    if !failures.isEmpty { FileHandle.standardError.write(Data(("\nCasos de reutilización, \(failures.count) fallos:\n" + failures.joined(separator: "\n") + "\n").utf8)) }
    precondition(failures.isEmpty, "\(failures.count) reuse cases failed.")
    print("Reuse cases: stopped steps, refusals, previews, names, little room, shared surfaces and two windows passed.")
}

/// A stopped step comes back by itself, and only it and what is on it are made.
@MainActor
private func checkReturn() async throws -> Desk {
    let desk = Desk("Vuelve un paso detenido"), plate = Plate()
    try await desk.build(plate.steps)
    let whole = desk.store.bodies.map(\.volume)
    // Away from the plate top there is no such rim: the hole goes through the side instead.
    var made = try await desk.apply("agujero de lado", Feature(id: plate.hole.id, operation: .hole(plate.block.id, .xz, 20, 5, 4), name: "Agujero"))
    desk.check(desk.store.stops.mapValues(\.cause) == [plate.bevel.id: .lost, plate.copy.id: .dependency(plate.bevel.id)], "se detienen \(desk.store.stops)")
    desk.check(made == [plate.hole.id], "al detenerse rehace \(made.count) pasos")
    made = try await desk.apply("otra barra", Feature(id: plate.bar.id, operation: .cylinder(6, 10), name: "Barra"))
    desk.check(made == [plate.bar.id] && desk.store.stops.count == 2, "con pasos detenidos rehace \(made.count)")
    made = try await desk.apply("agujero de siempre", plate.hole)
    desk.check(made == [plate.hole.id, plate.bevel.id, plate.copy.id] && desk.store.stops.isEmpty, "al volver rehace \(made.count), detenidos \(desk.store.stops.count)")
    desk.check(zip(desk.store.bodies.map(\.volume).sorted().suffix(2), whole.sorted().suffix(2)).allSatisfy { $0 == $1 }, "no vuelve al mismo volumen")
    for back in [true, true, false, false] { _ = try await desk.made(back ? "deshacer" : "rehacer") { desk.store.moveHistory(back: back) } }
    return desk
}

@MainActor
private func checkRefusedThenGood() async throws -> Desk {
    let desk = Desk("Rechazo y edición válida"), plate = Plate()
    try await desk.build(plate.steps)
    let shown = Shown("", desk.store)
    // Refused by the engine, and because the step itself would stop, which is only known when all has been calculated.
    let outside = Feature(id: plate.hole.id, operation: .hole(plate.block.id, .xy, 200, 15, 10), name: "Agujero")
    let lost = EdgeReference(sides: [[FaceName(step: plate.block.id, key: "x")], [FaceName(step: plate.block.id, key: "y")]], parts: 1, ends: [])
    let stops = Feature(id: plate.bevel.id, operation: .detail(plate.hole.id, Detail(kind: .chamfer, face: 0, edge: 1, edgeReference: lost), 2), name: "Chaflán")
    for bad in [outside, stops] {
        let revision = desk.store.revision
        _ = try await desk.apply("rechazo de \(bad.title)", bad)
        desk.check(desk.store.issue != nil && desk.store.revision == revision, "se acepta \(bad.title)")
        if let wrong = try difference(Shown("", desk.store), shown) { desk.check(false, "el rechazo cambia: \(wrong)") }
        var bar = desk.store.project.features.first { $0.id == plate.bar.id }!
        bar.operation = .cylinder(bad.id == outside.id ? 6 : 7, 10)
        let made = try await desk.apply("válida tras \(bad.title)", bar)
        desk.check(desk.store.issue == nil && made == [plate.bar.id], "la válida rehace \(made.count): \(desk.store.issue ?? "")")
        desk.store.moveHistory(back: true)
        try await desk.settle()
    }
    return desk
}

@MainActor
private func checkPreviewThenUndo() async throws -> Desk {
    let desk = Desk("Vista previa y deshacer"), plate = Plate()
    try await desk.build(plate.steps)
    let first = Shown("", desk.store)
    _ = try await desk.apply("otra barra", Feature(id: plate.bar.id, operation: .cylinder(6, 10), name: "Barra"))
    let second = Shown("", desk.store)
    desk.store.previewFeature(Feature(id: plate.block.id, operation: .box(50, 30, 10), name: "Placa"))
    try await desk.settle()
    desk.check(desk.store.featurePreview?.contains { abs($0.dimensions.x - 50) < 1e-3 } == true, "no hay vista previa")
    desk.store.clearFeaturePreview()
    _ = try await desk.made("deshacer") { desk.store.moveHistory(back: true) }
    if let wrong = try difference(Shown("", desk.store), first) { desk.check(false, "deshacer: \(wrong)") }
    // Cancelled while it is still being calculated.
    desk.store.previewFeature(Feature(id: plate.block.id, operation: .box(60, 30, 10), name: "Placa"))
    desk.store.clearFeaturePreview()
    try await desk.settle()
    desk.check(desk.store.featurePreview == nil, "vuelve una vista previa cancelada")
    _ = try await desk.made("rehacer") { desk.store.moveHistory(back: false) }
    if let wrong = try difference(Shown("", desk.store), second) { desk.check(false, "rehacer: \(wrong)") }
    return desk
}

/// A stopped step names the one it waits for, also after that one gets another name.
@MainActor
private func checkRename() async throws -> Desk {
    let desk = Desk("Renombrar"), plate = Plate()
    try await desk.build(plate.steps)
    _ = try await desk.apply("agujero de lado", Feature(id: plate.hole.id, operation: .hole(plate.block.id, .xz, 20, 5, 4), name: "Agujero"))
    func message() -> String { desk.store.stops[plate.copy.id]?.message ?? "sin mensaje" }
    desk.check(message().contains("«Chaflán»"), message())
    var bevel = desk.store.project.features.first { $0.id == plate.bevel.id }!
    bevel.name = "Bisel"
    let i = desk.store.project.features.firstIndex { $0.id == plate.bevel.id }!
    _ = try await desk.made("nombre desde la lista") { desk.store.organize { $0.features[i].name = "Bisel" } }
    desk.check(message().contains("«Bisel»"), "desde la lista de pasos: \(message())")
    var bar = plate.bar
    bar.operation = .cylinder(8, 10)
    _ = try await desk.apply("otra edición", bar)
    desk.check(message().contains("«Bisel»"), "tras otra edición: \(message())")
    return desk
}

/// With room for part of the design, what does not fit is made again and the rest is not.
@MainActor
private func checkRoom() async throws -> Desk {
    let desk = Desk("Poco sitio"), limit = Kernel.queue.sync { Kernel.keptLimit }
    let plates = (0..<4).map { i in
        let block = Feature(operation: .box(20, 20, 10 + Double(i))), hole = Feature(operation: .hole(block.id, .xy, 10, 10, 4))
        return [block, hole, Feature(operation: .transform(hole.id, Placement(x: Double(i) * 30)))]
    }, steps = plates.flatMap { $0 }
    let wheels = [Feature(operation: .gear(SpurGear(teeth: 20))), Feature(operation: .gear(SpurGear(teeth: 30)))]
    try await desk.build(steps + wheels + [Feature(operation: .transmission(wheels[0].id, wheels[1].id, 0))])
    let whole = Kernel.queue.sync { Kernel.keptBytes }
    // The wheels are most of it, so a wheel is dropped while the plates before it stay.
    for part in [2, 3, 20, 200] {
        Kernel.queue.sync { Kernel.keptLimit = whole / part }
        for (i, height) in [(0, 15.0), (9, 16.0)] {
            _ = try await desk.apply("prepara", desk.store.project.features[i])
            var block = desk.store.project.features[i]
            block.operation = .box(20, 20, height + Double(part) / 100)
            let made = try await desk.apply("1/\(part), paso \(i + 1)", block)
            desk.check(made.isSuperset(of: steps[i..<(i + 3)].map(\.id)), "1/\(part): no rehace lo que cambia")
            if part == 2 { desk.check(made.count > 3 && made.count < 15, "1/\(part): rehace \(made.count) de 15") }
        }
        for back in [true, false] { _ = try await desk.made("historial con 1/\(part)") { desk.store.moveHistory(back: back) } }
    }
    Kernel.queue.sync { Kernel.keptLimit = limit }
    return desk
}

/// Chamfers on a loft make Open CASCADE add knots to its surface, also when they are refused. The body that is kept must not get them.
@MainActor
private func checkSharedSurface() async throws -> Desk {
    let desk = Desk("Superficie compartida")
    let low = Feature(operation: .sketch(.xy, false, 0, 0, 14, 10)), high = Feature(operation: .sketch(.xy, false, 0, 0, 8, 6)), arm = Feature(operation: .loft(low.id, high.id, 70))
    let round = Feature(operation: .detail(arm.id, Detail(kind: .fillet, face: 0, edge: 6), 1.5)), tip = Feature(operation: .detail(round.id, Detail(kind: .chamfer, face: 5, edge: 0), 0.5))
    try await desk.build([low, high, arm, round, tip])
    for (kind, size) in [(DetailKind.chamfer, 1.0), (.fillet, 1.375)] {
        _ = try await desk.apply("\(kind) de \(size)", Feature(operation: .detail(tip.id, Detail(kind: kind, face: 0, edge: 8), size)))
        desk.check((desk.store.issue == nil) == (kind == .chamfer), "\(kind): \(desk.store.issue ?? "aceptado")")
        if desk.store.issue == nil { _ = try await desk.made("deshacer") { desk.store.moveHistory(back: true) } }
        _ = try await desk.apply("copia tras \(kind) de \(size)", Feature(operation: .transform(tip.id, Placement(x: 40, degrees: 35, copy: true))))
        // The next one starts from shapes that nobody touched.
        Kernel.forget()
        _ = try await desk.made("sin la copia") { desk.store.moveHistory(back: true) }
    }
    return desk
}

/// The same file in two windows, with the edits asked at the same time.
@MainActor
private func checkSameDocument() async throws -> [String] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("ventanas-\(UUID().uuidString).otriform"), plate = Plate()
    defer { try? FileManager.default.removeItem(at: file) }
    try JSONEncoder().encode(Project(features: plate.steps)).write(to: file)
    let one = Desk("Ventana 1"), two = Desk("Ventana 2")
    for desk in [one, two] { desk.store.open(from: file); try await desk.settle(); desk.note("al abrir") }
    one.check(one.store.project.documentId == two.store.project.documentId, "no es el mismo documento")
    for round in 1...4 {
        let high = Feature(id: plate.block.id, operation: .box(40, 30, 10 + Double(round)), name: "Placa")
        let wide = Feature(id: plate.hole.id, operation: round % 2 == 0 ? plate.hole.operation : .hole(plate.block.id, .xz, 20, 5, 4), name: "Agujero")
        for (desk, feature) in [(one, high), (two, wide)] { desk.store.soloStep = feature.id; desk.store.apply(feature) }
        for desk in [one, two] { try await desk.settle(); desk.note("vuelta \(round)") }
        for desk in [one, two] { desk.store.moveHistory(back: true) }
        for desk in [one, two] { try await desk.settle(); desk.note("deshacer \(round)") }
        for desk in [two, one] { desk.store.moveHistory(back: false) }
        for desk in [one, two] { try await desk.settle(); desk.note("rehacer \(round)") }
        for desk in [one, two] { desk.check(desk.store.issue == nil, desk.store.issue ?? "") }
    }
    for desk in [one, two] { try desk.compare() }
    return one.failures + two.failures
}
