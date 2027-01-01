import Foundation

/// Tasks 27.12 and 28.28: one old document through both phases, as a person would take it.
@MainActor
func checkClosingJourney() async throws {
    let store = Workspace()
    func settle(stopped: Int = 0, line: UInt = #line) async throws {
        while store.busy { try await Task.sleep(for: .milliseconds(2)) }
        precondition(store.issue == nil, store.issue ?? "", line: line)
        precondition(store.stops.count == stopped, "\(store.stops)", line: line)
    }
    func same(_ bodies: [Body], line: UInt = #line) {
        precondition(bodies.map(\.id) == store.bodies.map(\.id), line: line)
        for (a, b) in zip(bodies, store.bodies) { precondition(abs(a.volume - b.volume) < 1e-6 * a.volume, "\(a.volume) \(b.volume)", line: line) }
    }
    let original = URL(fileURLWithPath: "tests/referencias/taladro-esquina.otriform"), bytes = try Data(contentsOf: original)
    let file = URL.temporaryDirectory.appending(path: "otriform-cierre-\(UUID()).otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    try bytes.write(to: file)

    // Version 7 opens, and the file stays as it was until it is saved.
    store.open(from: file)
    try await settle()
    let untouched = try Data(contentsOf: file)
    precondition(untouched == bytes)
    let first = store.bodies, steps = store.project.features
    guard case .hole(let plate, let plane, _, _, _) = steps[1].operation, case .detail(let drilled, let detail, let radius) = steps[2].operation,
          let named = detail.edgeReference else { fatalError("\(steps.map(\.operation))") }

    // An earlier step takes the rounded corner away: that step stops, the rest is still there.
    var lost: SIMD2<Double>?
    for corner in [SIMD2(0.0, 0.0), SIMD2(60, 0), SIMD2(60, 40), SIMD2(0, 40)] where lost == nil {
        var next = store.project
        next.features[1].operation = .hole(plate, plane, corner.x, corner.y, 8)
        if try !Kernel.regenerate(next).stops.isEmpty { lost = corner }
    }
    guard let lost else { fatalError("Ninguna esquina pierde la arista") }
    var moved = steps[1]
    moved.operation = .hole(plate, plane, lost.x, lost.y, 8)
    store.apply(moved)
    try await settle(stopped: 1)
    precondition(store.stops[steps[2].id] != nil && store.exportWarning != nil && store.bodies.count == 1)

    // Repaired on the opposite corner.
    let other = SIMD2(60 - lost.x, 40 - lost.y)
    let edges = Dictionary(grouping: store.bodies[0].outlines, by: \.face).filter {
        $0.value.allSatisfy { abs(Double($0.x) - other.x) < 1e-3 && abs(Double($0.y) - other.y) < 1e-3 }
    }
    precondition(edges.count == 1, "\(edges.keys)")
    var repaired = store.project.features[2]
    repaired.operation = .detail(drilled, Detail(kind: .fillet, face: 0, edge: edges.keys.first!), radius)
    store.apply(repaired)
    try await settle()
    guard case .detail(_, let now, _) = store.project.features[2].operation else { fatalError() }
    precondition(now.edgeReference != nil && now.edgeReference != named)

    // Variables and two configurations.
    store.setVariables("ancho = 60 mm") { precondition($0 == nil, $0 ?? "") }
    try await settle()
    var linked = store.project.features[0]
    linked.formulas = ["width": "ancho"]
    store.apply(linked)
    try await settle()
    func configure(_ change: ConfigurationChange) async throws {
        store.changeConfiguration(change) { precondition($0 == nil, $0 ?? "") }
        try await settle()
    }
    try await configure(.create("Normal"))
    try await configure(.create("Grande"))
    store.setVariables("ancho = 90 mm") { precondition($0 == nil, $0 ?? "") }
    try await settle()
    precondition(abs(store.bodies[0].dimensions.x - 90) < 0.01)

    // A tube along a path in space beside it.
    var path = try Path3D(points: [SIMD3(0, 0, 40), [60, 0, 40], [60, 40, 70]].map { Path3DPoint(position: $0) })
    try path.insertControl([30, -15, 35], side: 0, at: 0)
    try path.setTangent(1, true)
    let line = Feature(operation: .path3D(path)), tube = Feature(operation: .sweep(line.id, 2))
    store.apply(line)
    try await settle()
    store.apply(tube)
    try await settle()
    precondition(store.bodies.count == 2 && store.bodies.allSatisfy { $0.isClosedMesh() })

    // Undo and redo, both configurations, and a whole calculation agree with what was kept.
    let last = store.bodies
    for _ in 0..<2 { store.moveHistory(back: true); try await settle() }
    precondition(store.bodies.count == 1)
    for _ in 0..<2 { store.moveHistory(back: false); try await settle() }
    same(last)
    try await configure(.activate("Normal"))
    precondition(abs(store.bodies[0].dimensions.x - 60) < 0.01 && store.bodies.count == 2)
    try await configure(.activate("Grande"))
    same(last)
    Kernel.forget()
    same(try Kernel.bodies(store.project))

    // Saved, closed and opened again.
    store.save(to: file)
    try await settle()
    let project = store.project
    store.new()
    store.open(from: file)
    try await settle()
    same(last)
    precondition(store.project.features.map(\.operation) == project.features.map(\.operation)
        && store.project.schemaVersion == Project.currentVersion && store.project.configurations?.active == "Grande")

    // Each body goes out as STEP and comes back.
    for body in last {
        let back = try Kernel.bodies(Project(features: [Feature(operation: .imported(
            try Kernel.importSTEP(Kernel.export(project, body: body.id, stl: false, deflection: 0.05))))]))[0]
        precondition(abs(back.volume - body.volume) < 1e-3 * body.volume, "STEP \(body.volume) \(back.volume)")
    }
    precondition(abs(first[0].volume - last[0].volume) > 1)
    print("Closing journey: version 7, stop, repair, variables, configurations, 3D path, undo, reopen and STEP passed.")
}
