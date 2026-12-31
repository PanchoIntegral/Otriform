import Foundation
import OtriformEngine

// What `Kernel` keeps from the last regeneration. Outside its queue nothing is kept or used, so there every result is a whole calculation.

private typealias Result = (project: Project, bodies: [Body], stops: [UUID: StepStop])

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: @autoclosure () -> String = "", line: UInt = #line) rethrows {
    guard try !condition() else { return }
    let text = what()
    FileHandle.standardError.write(Data("ReuseChecks.swift:\(line) \(text)\n".utf8))
    preconditionFailure(text, line: line)
}

private func inQueue<T>(_ action: () throws -> T) rethrows -> T { try Kernel.queue.sync(execute: action) }

private func edited(_ project: Project, _ i: Int, _ operation: Operation) -> Project {
    var next = project
    next.features[i].operation = operation
    return next
}

/// Nil when both are the same to the last bit: document, bodies, meshes, measures and stops.
private func difference(_ a: Result, _ b: Result) throws -> String? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    func bytes(_ points: [FXVertex]) -> Data { points.withUnsafeBytes { Data($0) } }
    if try encoder.encode(a.project) != encoder.encode(b.project) { return "documento" }
    if a.stops != b.stops { return "detenidos" }
    if a.bodies.map(\.id) != b.bodies.map(\.id) { return "cuerpos" }
    for (x, y) in zip(a.bodies, b.bodies) {
        if x.volume != y.volume || x.centroid != y.centroid || x.dimensions != y.dimensions { return "medidas \(x.volume) ≠ \(y.volume)" }
        if bytes(x.vertices) != bytes(y.vertices) || bytes(x.outlines) != bytes(y.outlines) { return "malla" }
        if x.finish != y.finish || x.material != y.material || String(describing: x.motion) != String(describing: y.motion) { return "acabado, material o movimiento" }
    }
    return nil
}

/// Regenerates in the queue, compares with the whole calculation and gives back the steps that were made.
@discardableResult
private func same(_ project: Project, line: UInt = #line) throws -> (project: Project, made: [UUID]) {
    let (kept, made) = try inQueue { (try Kernel.regenerate(project), Kernel.made) }
    let wrong = try difference(kept, Kernel.regenerate(project))
    expect(wrong == nil, wrong ?? "", line: line)
    return (kept.project, made)
}

private func failure(_ action: () throws -> Void) -> String? {
    do { try action(); return nil } catch { return error.localizedDescription }
}

func checkReuse() throws {
    Kernel.forget()
    var chainProject = try same(Project(features: chain(12))).project
    let initial = chainProject
    chainProject.features[5].suppressed = true
    let inactive = Array(initial.features.dropFirst(5).map(\.id))
    expect(chainProject.affected(since: initial) == inactive)
    expect(Set(StepGraph(chainProject).suppressedBy.keys) == Set(inactive))
    try expect(same(chainProject).made.isEmpty)
    let restored = try same(initial)
    expect(restored.made == inactive)
    let reference = initial.features[9].operation.selection?.edgeReference
    expect(reference != nil && restored.project.features[9].operation.selection?.edgeReference == reference)
    let driven = Feature(operation: .box(1, 1, 10), formulas: ["width": "ancho", "length": "ancho / 1,5"])
    let independent = Feature(operation: .box(10, 10, 10))
    var parametric = try same(Project(features: [driven, independent], variables: "ancho = 60")).project
    parametric.variables = "ancho = 90"
    let resized = try same(parametric)
    expect(resized.made == [driven.id] && resized.project.features[0].operation == .box(90, 60, 10))
    try checkChain()
    try checkMissingDependency()
    try checkRefused()
    try checkSameSteps()
    try checkWheels()
    try checkLimit()
    if ProcessInfo.processInfo.environment["OTRIFORM_LIMIT"] != nil { try checkFull() }
    try checkImported()
    try checkOutside()
    Kernel.forget()
    print("Reuse: one step made out of 100, missing dependency noticed, refusals, equal steps, wheels, limit, import and other threads passed.")
}

private func checkChain() throws {
    let (opened, all) = try same(Project(features: chain(100)))
    let ids = opened.features.map(\.id)
    expect(all == ids)
    guard case .detail(let body, let detail, _) = opened.features[99].operation else { preconditionFailure() }
    let last = edited(opened, 99, .detail(body, detail, 0.7))
    let (after, one) = try same(last)
    expect(one == [ids[99]], "\(one.count) pasos al editar el último")
    try expect(same(opened).made == [ids[99]], "deshacer")
    try expect(same(after).made == [ids[99]], "rehacer")
    try expect(same(after).made == [], "nada")
    try same(opened)
    guard case .hole(let base, let plane, let u, let v, _) = opened.features[50].operation else { preconditionFailure() }
    let middle = edited(opened, 50, .hole(base, plane, u, v, 4))
    expect(middle.affected(since: opened) == Array(ids[50...]))
    try expect(same(middle).made == Array(ids[50...]))
    try same(opened)
    var dressed = opened
    (dressed.features[0].material, dressed.features[0].finish, dressed.features[0].name) = (PhysicalMaterial(name: "Acero", density: 7.85), .jade, "Placa")
    try expect(same(dressed).made == [], "acabado, material y nombre")
    try expect(same(Project(features: Array(opened.features.dropLast()))).made == [], "quitar el último")
}

/// If the graph left out a step that depends on the edit, the comparison of these checks has to see it.
private func checkMissingDependency() throws {
    let opened = try same(Project(features: chain(12))).project
    guard case .hole(let base, let plane, let u, let v, _) = opened.features[5].operation else { preconditionFailure() }
    let next = edited(opened, 5, .hole(base, plane, u, v, 4))
    for i in 6..<12 {
        inQueue { Kernel.overlooked = [opened.features[i].id] }
        let wrong = try difference(inQueue { try Kernel.regenerate(next) }, Kernel.regenerate(next))
        inQueue { Kernel.overlooked = [] }
        expect(wrong != nil, "no se nota que falta el paso \(i + 1)")
        try same(opened)
    }
}

/// What was refused leaves the shown document as it was, ready to go on.
private func checkRefused() throws {
    let block = Feature(operation: .box(20, 20, 10)), hole = Feature(operation: .hole(block.id, .xy, 10, 10, 4))
    let round = Feature(operation: .detail(hole.id, Detail(kind: .fillet, face: 0, edge: 1), 1))
    let shown = try same(Project(features: [block, hole, round])).project
    let gone = edited(shown, 2, .detail(hole.id, Detail(kind: .fillet, face: 0, edge: 999), 1))
    let lost = EdgeReference(sides: [[FaceName(step: block.id, key: "x")], [FaceName(step: block.id, key: "y")]], parts: 1, ends: [])
    let stopped = edited(shown, 2, .detail(hole.id, Detail(kind: .fillet, face: 0, edge: 1, edgeReference: lost), 1))
    // By the engine, and after everything else was calculated.
    for (next, needed) in [(edited(shown, 1, .hole(block.id, .xy, 90, 90, 4)), hole.id), (gone, round.id), (stopped, round.id)] {
        let message = failure { _ = try inQueue { try Kernel.regenerate(next, from: shown, needed: [needed]) } }
        expect(message != nil && message == failure { _ = try Kernel.regenerate(next, from: shown, needed: [needed]) }, message ?? "aceptado")
        try expect(same(shown).made == [])
    }
    // A step that stops and goes on again, and a file, which never uses what is kept.
    let result = try inQueue { try Kernel.regenerate(stopped) }
    expect(result.stops.keys.elementsEqual([round.id]) && result.bodies.map(\.id) == [hole.id])
    try expect(same(stopped).made == [])
    try expect(same(shown).made == [round.id])
    let files = try (inQueue { try Kernel.export(shown, body: round.id, stl: true, deflection: 0.02) }, Kernel.export(shown, body: round.id, stl: true, deflection: 0.02))
    expect(files.0 == files.1)
    expect(inQueue { Kernel.made.count } == 3, "exportar calcula todo")
    try expect(same(shown).made == [])
}

/// Two documents whose steps have the same identifiers, as a copy has.
private func checkSameSteps() throws {
    let one = try same(Project(features: chain(12))).project
    var two = one, moved = one
    two.documentId = UUID()
    two.features[0].operation = .box(330, 170, 14)
    let other = Feature(operation: .cylinder(5, 5))
    moved.features.insert(other, at: 0)
    moved.features[1].operation = .cylinder(200, 10)
    for project in [two, one, moved, two, moved, one] { try same(project) }
    // The same identifier for a step of another kind.
    try same(Project(features: [Feature(id: one.features[0].id, operation: .sketch(.xy, false, 0, 0, 5, 5)),
                                Feature(id: one.features[1].id, operation: .extrude(one.features[0].id, 5))]))
    try same(one)
}

/// A wheel that drives another one cannot move, and that is not in the graph.
private func checkWheels() throws {
    let wheels = (0..<3).map { _ in Feature(operation: .gear(SpurGear(teeth: 20))) }
    let train = Feature(operation: .transmission(wheels[0].id, wheels[1].id, 0)), other = Feature(operation: .transmission(wheels[1].id, wheels[2].id, 90))
    let shown = try same(Project(features: wheels + [train])).project
    var next = shown
    next.features.insert(other, at: 3)
    expect(!next.affected(since: shown).contains(train.id))
    let message = failure { _ = try inQueue { try Kernel.regenerate(next) } }
    expect(message != nil && message == failure { _ = try Kernel.regenerate(next) }, message ?? "aceptado")
    try same(shown)
}

private func checkLimit() throws {
    let limit = Kernel.keptLimit, opened = try same(Project(features: chain(30))).project, whole = inQueue { Kernel.keptBytes }
    expect(whole > 0)
    inQueue { Kernel.keptLimit = whole / 3 }
    try same(opened)
    let bytes = inQueue { Kernel.keptBytes }
    expect(bytes > 0 && bytes <= whole / 3, "\(bytes) de \(whole)")
    let made = try same(opened).made
    expect(made.count > 1 && made.count < 30 && made == opened.features.suffix(made.count).map(\.id), "\(made.count) pasos")
    inQueue { Kernel.keptLimit = 0 }
    try same(opened)
    try expect(same(opened).made.count == 30)
    inQueue { Kernel.keptLimit = limit }
}

/// More than fits: a document with all the steps it can have, a plate with 511 holes. Takes some minutes, so only OTRIFORM_LIMIT=1 asks for it.
private func checkFull() throws {
    Kernel.forget()
    let limit = 256 * 1024 * 1024, start = Date()
    expect(inQueue { Kernel.keptLimit } == limit)
    let opened = try inQueue { try Kernel.regenerate(Project(features: holes(511))) }.project, ids = opened.features.map(\.id)
    let bytes = inQueue { Kernel.keptBytes }
    expect(bytes > limit * 9 / 10 && bytes <= limit, "\(bytes)")
    guard case .hole(let base, let plane, let u, let v, _) = opened.features[511].operation else { preconditionFailure() }
    let made = try same(edited(opened, 511, .hole(base, plane, u, v, 4))).made
    expect(made.count > 1 && made.count < 256 && made == ids.suffix(made.count), "\(made.count) pasos")
    expect(inQueue { Kernel.keptBytes } <= limit)
    let before = bytesInUse()
    inQueue { Kernel.forget() }
    inQueue {}
    let real = before - bytesInUse()
    expect(real <= limit * 11 / 10, "\(real) ocupados")
    print(String(format: "Limit: 511 holes keep %.0f MiB (%.0f in use) and make the last %d steps again, as calculated from nothing. %.0f s.",
                 Double(bytes) / 1_048_576, Double(real) / 1_048_576, made.count, Date().timeIntervalSince(start)))
}

private func checkImported() throws {
    let block = Feature(operation: .box(20, 20, 10))
    let step = try Kernel.export(Project(features: [block]), body: block.id, stl: false, deflection: 0.05)
    let imported = Feature(operation: .imported(try Kernel.importSTEP(step))), hole = Feature(operation: .hole(imported.id, .xy, 10, 10, 4))
    let opened = try same(Project(features: [imported, hole])).project
    let again = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(opened))
    try expect(same(edited(again, 1, .hole(imported.id, .xy, 10, 10, 5))).made == [hole.id])
    // As big as a document can hold, in two different places in memory.
    let big = Data(repeating: 7, count: 24 * 1024 * 1024), copy = Data(Array(big))
    let a = Project(features: [Feature(id: block.id, operation: .imported(big))]), b = Project(features: [Feature(id: block.id, operation: .imported(copy))])
    let start = DispatchTime.now().uptimeNanoseconds
    expect(a.affected(since: b).isEmpty)
    let time = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    expect(time < 100, "\(time) ms")
    print(String(format: "Comparing 24 MiB of imported geometry: %.2f ms.", time))
}

/// Other threads get whole results and leave alone what is kept, also at the same time.
private func checkOutside() throws {
    let shown = try same(Project(features: chain(12))).project, bytes = inQueue { Kernel.keptBytes }
    guard case .hole(let base, let plane, let u, let v, _) = shown.features[8].operation else { preconditionFailure() }
    let other = edited(shown, 8, .hole(base, plane, u, v, 3))
    _ = try Kernel.regenerate(other)
    expect(inQueue { Kernel.keptBytes } == bytes)
    let good = try (Kernel.regenerate(shown), Kernel.regenerate(other)), lock = NSLock()
    var wrong: [String] = []
    DispatchQueue.concurrentPerform(iterations: 16) { i in
        do {
            let project = i % 4 < 2 ? shown : other, wanted = i % 4 < 2 ? good.0 : good.1
            let result = try i % 2 == 0 ? inQueue { try Kernel.regenerate(project) } : Kernel.regenerate(project)
            if let what = try difference(result, wanted) { lock.withLock { wrong.append(what) } }
        } catch { lock.withLock { wrong.append(error.localizedDescription) } }
    }
    expect(wrong.isEmpty, wrong.joined(separator: ", "))
}

/// Two windows by turns, one with a copy of the document of the other, and closing.
@MainActor
func checkReuseInWindows() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reuso-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("cadena.otriform"), one = Workspace(), two = Workspace()
    try JSONEncoder().encode(Project(features: chain(12))).write(to: file)
    func settle() async throws { while one.busy || two.busy { try await Task.sleep(for: .milliseconds(1)) } }
    one.open(from: file)
    try await settle()
    two.open(from: file, asCopy: true)
    try await settle()
    expect(one.project.documentId != two.project.documentId && one.project.features.map(\.id) == two.project.features.map(\.id))
    for round in 1...3 {
        for (store, i) in [(one, 0), (two, 6)] {
            var feature = store.project.features[i]
            switch feature.operation {
            case .box(let x, let y, let z): feature.operation = .box(x, y, z + Double(round))
            case .hole(let base, let plane, let u, let v, let d): feature.operation = .hole(base, plane, u, v, d - Double(round) / 2)
            default: preconditionFailure()
            }
            store.soloStep = feature.id
            store.apply(feature)
        }
        // Both were asked at once.
        try await settle()
        one.moveHistory(back: true)
        try await settle()
        one.moveHistory(back: false)
        try await settle()
        for store in [one, two] {
            expect(store.issue == nil, store.issue ?? "")
            let wrong = try difference((store.project, store.bodies, store.stops), Kernel.regenerate(store.project))
            expect(wrong == nil, wrong ?? "")
        }
    }
    expect(inQueue { Kernel.keptBytes } > 0)
    // Another document takes the place of what was kept, and a new one leaves nothing.
    let small = folder.appendingPathComponent("caja.otriform"), box = Feature(operation: .box(1, 1, 1))
    try JSONEncoder().encode(Project(features: [box])).write(to: small)
    let before = inQueue { Kernel.keptBytes }
    two.open(from: small)
    try await settle()
    expect(inQueue { Kernel.keptBytes } < before / 5)
    two.new()
    try await settle()
    expect(inQueue { Kernel.keptBytes } == 0 && two.bodies.isEmpty)
    print("Reuse in windows: turns, copy with the same steps, undo and closing passed.")
}
