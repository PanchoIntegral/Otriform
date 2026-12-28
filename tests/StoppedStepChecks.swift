import Foundation
import OtriformEngine
import simd

/// Steps that lose their face or edge stop on their own, and the rest of the design goes on.
@MainActor
func checkStoppedSteps() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("detenidos-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await checkStop(in: folder)
    try await checkStoppedSketch()
    try await checkStoppedCopies()
    try await checkStoppedGear()
    try await checkUnnamedNumber()
    print("Stopped steps: partial result, reopening, repair, removal, proposals, exports, copies and gears passed.")
}

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: String = "", line: UInt = #line) throws {
    let passed = try condition()
    if !passed { FileHandle.standardError.write(Data("StoppedStepChecks.swift:\(line) \(what)\n".utf8)) }
    precondition(passed, what, line: line)
}

@MainActor
private func settle(_ store: Workspace) async throws { while store.busy { try await Task.sleep(for: .milliseconds(1)) } }

/// The error, if any.
@MainActor @discardableResult
private func apply(_ feature: Feature, to store: Workspace) async throws -> String? {
    store.issue = nil
    store.apply(feature)
    try await settle(store)
    return store.issue
}

@MainActor
private func built(_ features: [Feature]) async throws -> Workspace {
    let store = Workspace()
    for feature in features {
        store.soloStep = feature.id
        let issue = try await apply(feature, to: store)
        try expect(issue == nil && store.stops.isEmpty, "\(feature.title): \(issue ?? "\(store.stops)")")
    }
    return store
}

@MainActor
private func propose(_ json: String, to store: Workspace) async throws -> String? {
    do {
        let operations = try JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8))
        store.resolveChat(try await store.proposeChat(operations, from: store.chatSnapshot).plan.id, approve: true)
        return store.issue
    } catch { return error.localizedDescription }
}

@MainActor
private func volumes(_ store: Workspace) -> [UUID: Double] {
    Dictionary(uniqueKeysWithValues: store.bodies.map { ($0.id, ($0.volume * 1000).rounded() / 1000) })
}

private func written(_ project: Project) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try encoder.encode(project)
}

/// Number of the vertical edge at this corner, or of the flat face with this value in a coordinate.
private func upright(_ x: Float, _ y: Float, of body: Body) -> UInt32? {
    Dictionary(grouping: body.outlines, by: \.face).first { $0.value.allSatisfy { abs($0.x - x) < 0.01 && abs($0.y - y) < 0.01 } }?.key
}
private func flat(_ axis: Int, _ value: Float, of body: Body) -> UInt32? {
    Dictionary(grouping: body.vertices, by: \.face).first { $0.value.allSatisfy { abs(SIMD3($0.x, $0.y, $0.z)[axis] - value) < 0.01 } }.map { $0.key + 1 }
}

private func fillet(_ body: UUID, _ edge: UInt32, _ radius: Double = 2) -> Operation { .detail(body, Detail(kind: .fillet, face: 0, edge: edge), radius) }

@MainActor
private func checkStop(in folder: URL) async throws {
    let block = Feature(operation: .box(60, 40, 10)), tool = Feature(operation: .box(20, 20, 20))
    let place = Feature(operation: .transform(tool.id, Placement(x: 20, y: 10, z: 5))), cut = Feature(operation: .cut(block.id, place.id), name: "Bolsillo")
    let other = Feature(operation: .cylinder(5, 10), name: "Otro")
    let store = try await built([block, tool, place, cut, other])
    let edge = upright(60, 40, of: store.bodies.first { $0.id == cut.id }!)!
    let round = Feature(operation: fillet(cut.id, edge), name: "Esquina")
    let hole = Feature(operation: .hole(round.id, .xy, 8, 8, 4), name: "Taladro"), last = Feature(operation: .transform(hole.id, Placement(x: 5)), name: "Final")
    for feature in [round, hole, last] { let issue = try await apply(feature, to: store); try expect(issue == nil, issue ?? "") }
    let healthy = volumes(store), before = store.project
    try expect(store.exportWarning == nil && !store.chatContext.contains("stoppedSteps"))
    let away = Feature(id: place.id, operation: .transform(tool.id, Placement(x: 50, y: 30, z: -5)))

    // The assistant cannot stop what works.
    var issue = try await propose(#"[{"type":"transform","resultRef":"\#(place.id)","target":"\#(tool.id)","dxMm":50,"dyMm":30,"dzMm":-5,"axis":"Z","degrees":0,"copy":false}]"#, to: store)
    try expect(issue?.contains("Esquina · Ya no existe la arista elegida.") == true && written(store.project) == written(before), issue ?? "accepted")

    issue = try await apply(away, to: store)
    try expect(issue == nil && store.dirty, issue ?? "")
    try expect(store.stops.count == 3 && store.stops[round.id]?.cause == .lost && store.stops[hole.id]?.cause == .dependency(round.id)
        && store.stops[last.id]?.cause == .dependency(round.id), "\(store.stops)")
    try expect(store.stops[hole.id]!.message.contains("«Esquina»"))
    try expect(Set(store.bodies.map(\.id)) == [cut.id, other.id])
    func step(_ id: UUID) -> Operation { store.project.features.first { $0.id == id }!.operation }
    try expect(step(round.id) == before.features.first { $0.id == round.id }!.operation, "the stopped step changed")
    try expect(store.exportWarning?.contains("«Esquina»") == true && store.chatContext.contains("stoppedSteps"))
    let stopped = volumes(store), stops = store.stops

    // Reopening finds the same steps stopped and writes the same file.
    let file = folder.appendingPathComponent("a.otriform"), copy = folder.appendingPathComponent("b.otriform")
    store.save(to: file)
    try await settle(store)
    let reopened = Workspace()
    reopened.open(from: file)
    try await settle(reopened)
    try expect(reopened.issue == nil && !reopened.dirty && reopened.stops == stops && volumes(reopened) == stopped, reopened.issue ?? "\(reopened.stops)")
    reopened.save(to: copy)
    try await settle(reopened)
    try expect(try Data(contentsOf: file) == Data(contentsOf: copy))

    // Rejected and without a trace: changing the stopped step and leaving it so, one that depends on it, and using up its body.
    let revision = store.revision
    for (feature, name) in [(Feature(id: round.id, operation: fillet(cut.id, edge).pinned(as: step(round.id)), name: "Esquina"), "Esquina"),
                            (Feature(id: hole.id, operation: .hole(round.id, .xy, 8, 8, 5), name: "Taladro"), "Taladro"),
                            (Feature(operation: .hole(cut.id, .xy, 8, 8, 3)), "«Esquina»"),
                            (Feature(operation: .transform(cut.id, Placement(copy: true))), "«Esquina»"),
                            (Feature(operation: .transform(hole.id, Placement(x: 1, copy: true))), "«Esquina»")] {
        let issue = try await apply(feature, to: store)
        try expect(issue?.contains(name) == true && store.revision == revision && store.stops == stops, "\(name): \(issue ?? "accepted")")
    }
    // The rest goes on, by hand and through the assistant.
    issue = try await apply(Feature(id: other.id, operation: .cylinder(6, 10), name: "Otro"), to: store)
    try expect(issue == nil && store.stops == stops, issue ?? "")
    issue = try await propose(#"[{"type":"set_parameter","featureId":"\#(other.id)","parameter":"radius","valueMm":5},{"type":"rename","featureId":"\#(round.id)","name":"Esquina"}]"#, to: store)
    try expect(issue == nil && store.stops == stops && volumes(store) == stopped, issue ?? "")
    issue = try await propose(#"[{"type":"set_parameter","featureId":"\#(round.id)","parameter":"radius","valueMm":1}]"#, to: store)
    try expect(issue?.contains("Esquina") == true, issue ?? "accepted")

    // No export through MCP.
    store.startAgent()
    let reply = await store.agentCall(AgentRequest(token: store.session!.token, tool: "propose_export", documentId: store.project.documentId, bodyId: other.id,
                                                   baseRevision: store.revision, requestId: "a", planId: nil, operations: nil, format: "step", buildVolumeMm: nil))
    try expect(reply.error?.hasPrefix("STOPPED_STEPS") == true && reply.error?.contains("«Esquina»") == true && !store.hasProposal, reply.error ?? "accepted")
    store.stopAgent()

    // Going back to the old measure is enough.
    issue = try await apply(place, to: store)
    try expect(issue == nil && store.stops.isEmpty && volumes(store) == healthy, issue ?? "\(store.stops)")
    store.moveHistory(back: true)
    try await settle(store)
    try expect(store.stops == stops && volumes(store) == stopped)

    // Repair: preview, cancel, apply, undo and redo.
    let free = upright(0, 40, of: store.bodies.first { $0.id == cut.id }!)!
    let repair = Feature(id: round.id, operation: fillet(cut.id, free), name: "Esquina"), unrepaired = store.project
    store.previewFeature(repair)
    try await settle(store)
    try expect(store.issue == nil && Set(store.featurePreview!.map(\.id)) == [last.id, other.id])
    store.clearFeaturePreview(for: repair.id)
    try expect(written(store.project) == written(unrepaired) && store.stops == stops)
    issue = try await apply(repair, to: store)
    try expect(issue == nil && store.stops.isEmpty && Set(store.bodies.map(\.id)) == [last.id, other.id], issue ?? "\(store.stops)")
    try expect(step(round.id).selection?.isPinned == true && store.exportWarning == nil)
    let repaired = volumes(store)
    store.moveHistory(back: true)
    try await settle(store)
    try expect(written(store.project) == written(unrepaired) && store.stops == stops && volumes(store) == stopped)
    store.moveHistory(back: false)
    try await settle(store)
    try expect(store.stops.isEmpty && volumes(store) == repaired)
    store.moveHistory(back: true)
    try await settle(store)

    // The assistant can repair it as well, and also remove it.
    issue = try await propose(#"[{"type":"fillet","resultRef":"\#(round.id)","target":"\#(cut.id)","edgeNumber":\#(free),"radiusMm":2}]"#, to: store)
    try expect(issue == nil && store.stops.isEmpty && volumes(store) == repaired, issue ?? "\(store.stops)")
    store.moveHistory(back: true)
    try await settle(store)
    store.remove(round.id)
    try await settle(store)
    try expect(store.issue == nil && store.stops.isEmpty && Set(store.bodies.map(\.id)) == [last.id, other.id], store.issue ?? "\(store.stops)")
    store.moveHistory(back: true)
    try await settle(store)
    try expect(written(store.project) == written(unrepaired) && store.stops == stops)
}

private extension Operation {
    /// The same operation with the reference another one has.
    func pinned(as other: Operation) -> Operation {
        var result = self
        result.selection = other.selection
        return result
    }
}

/// A sketch has no body: its relief keeps the support in view.
@MainActor
private func checkStoppedSketch() async throws {
    let block = Feature(operation: .box(60, 40, 10)), tool = Feature(operation: .box(20, 60, 20))
    let place = Feature(operation: .transform(tool.id, Placement(x: 20, y: 30, z: 5))), cut = Feature(operation: .cut(block.id, place.id))
    let store = try await built([block, tool, place, cut])
    func sketch(_ face: UInt32) -> Operation {
        .polygon(PolygonSketch(support: SketchSupport(body: cut.id, face: face), vertices: [[-2, -2], [2, -2], [2, 2], [-2, 2]].map { SketchVertex(position: $0) }))
    }
    let end = flat(0, 60, of: store.bodies[0])!
    let profile = Feature(operation: sketch(end), name: "Marca"), relief = Feature(operation: .relief(profile.id, 1, false), name: "Relieve")
    for feature in [profile, relief] { let issue = try await apply(feature, to: store); try expect(issue == nil, issue ?? "") }
    let healthy = volumes(store)
    // The tool takes that end away.
    var issue = try await apply(Feature(id: place.id, operation: .transform(tool.id, Placement(x: 50, y: -5, z: -5))), to: store)
    try expect(issue == nil && store.stops.count == 2 && store.stops[profile.id]?.cause == .lost && store.stops[relief.id]?.cause == .dependency(profile.id)
        && store.bodies.map(\.id) == [cut.id], issue ?? "\(store.stops)")
    issue = try await apply(Feature(operation: .hole(cut.id, .xy, 8, 8, 3)), to: store)
    try expect(issue?.contains("«Relieve»") == true, issue ?? "accepted")
    issue = try await apply(Feature(id: profile.id, operation: sketch(flat(0, 0, of: store.bodies[0])!), name: "Marca"), to: store)
    try expect(issue == nil && store.stops.isEmpty && store.bodies.map(\.id) == [relief.id], issue ?? "\(store.stops)")
    for _ in 0..<2 {
        store.moveHistory(back: true)
        try await settle(store)
    }
    try expect(store.stops.isEmpty && volumes(store) == healthy)
}

/// One step is behind every equal piece, so all of them stop and come back together.
@MainActor
private func checkStoppedCopies() async throws {
    let block = Feature(operation: .box(20, 20, 20)), tool = Feature(operation: .box(10, 10, 40))
    let place = Feature(operation: .transform(tool.id, Placement(x: 5, y: 5, z: 15))), cut = Feature(operation: .cut(block.id, place.id))
    let copy = Feature(operation: .transform(cut.id, Placement(x: 50, copy: true))), mirror = Feature(operation: .mirror(cut.id, .yz, -20))
    let other = Feature(operation: .cylinder(5, 10))
    let store = try await built([block, tool, place, cut, copy, mirror, other])
    let round = Feature(operation: fillet(copy.id, upright(70, 20, of: store.bodies.first { $0.id == copy.id }!)!), name: "Esquina")
    var issue = try await apply(round, to: store)
    try expect(issue == nil && store.bodies.count == 4 && Set(store.bodies.map(\.volume).map { ($0 * 100).rounded() }).count == 2, issue ?? "")
    let healthy = volumes(store)
    issue = try await apply(Feature(id: place.id, operation: .transform(tool.id, Placement(x: 15, y: 15, z: -5))), to: store)
    try expect(issue == nil && store.stops[round.id]?.cause == .lost && store.stops.values.filter { $0.cause == .dependency(round.id) }.count >= 2, issue ?? "\(store.stops)")
    let stopped = store.project.features.first { $0.id == round.id }!, base = stopped.operation.base!
    let body = store.bodies.first { $0.id == base }
    try expect(body != nil, "the body to repair on is not in view")
    issue = try await apply(Feature(id: round.id, operation: fillet(base, upright(body!.minimum.x, 0, of: body!)!), name: "Esquina"), to: store)
    try expect(issue == nil && store.stops.isEmpty && Set(store.bodies.map(\.id)) == Set(healthy.keys), issue ?? "\(store.stops)")
    let equal = store.bodies.filter { $0.id != other.id }.map(\.volume)
    try expect(equal.count == 3 && equal.allSatisfy { abs($0 - equal[0]) < 1e-3 && abs($0 - (7500 - (4 - .pi) * 20)) < 0.01 }, "\(equal)")
}

/// The wheel of a stopped step stays in view, although the one that drives it moved on.
@MainActor
private func checkStoppedGear() async throws {
    let driver = Feature(operation: .gear(SpurGear(teeth: 20))), wheel = Feature(operation: .gear(SpurGear(teeth: 30)))
    let mesh = Feature(operation: .transmission(driver.id, wheel.id, 0))
    let store = try await built([driver, wheel, mesh])
    let body = store.bodies.first { $0.id == mesh.id }!
    let bore = Dictionary(grouping: body.outlines, by: \.face).filter { group in
        group.value.allSatisfy { abs(hypot(Double($0.x) - body.centroid.x, Double($0.y) - body.centroid.y) - 3) < 0.05 && $0.z > 7.9 }
    }.keys.first!
    let drill = Feature(operation: fillet(mesh.id, bore, 0.5), name: "Borde"), moved = Feature(operation: .transform(driver.id, Placement(z: 20)), name: "Motriz")
    for feature in [drill, moved] { let issue = try await apply(feature, to: store); try expect(issue == nil, issue ?? "") }
    // Without a bore there is no rim.
    let issue = try await apply(Feature(id: wheel.id, operation: .gear(SpurGear(teeth: 30, bore: 0))), to: store)
    try expect(issue == nil && store.stops[drill.id]?.cause == .lost && Set(store.bodies.map(\.id)) == [mesh.id, moved.id], issue ?? "\(store.stops)")
}

/// Without a reference nothing can tell later that the number is wrong, so the edit fails.
@MainActor
private func checkUnnamedNumber() async throws {
    let block = Feature(operation: .box(20, 20, 20)), hole = Feature(operation: .hole(block.id, .xy, 10, 10, 4))
    var features = [block, hole], last = hole.id
    for _ in 0..<15 {
        let copy = Feature(operation: .transform(last, Placement(copy: true))), union = Feature(operation: .fuse(last, copy.id))
        features += [copy, union]
        last = union.id
    }
    let project = try Kernel.regenerate(Project(features: features + [Feature(operation: fillet(last, 1, 1), name: "Borde")])).project
    try expect(project.features.last!.operation.selection?.isPinned == false)
    var next = project
    next.features[0].operation = .box(30, 20, 20)
    do {
        _ = try Kernel.regenerate(next, from: project)
        try expect(false, "accepted")
    } catch { try expect(error.localizedDescription.contains("Borde · No se puede seguir"), error.localizedDescription) }
}
