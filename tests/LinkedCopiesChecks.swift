import Foundation
import OtriformEngine
import simd

private func near(_ a: Double, _ b: Double, _ what: String = "", line: UInt = #line) {
    precondition(abs(a - b) < 1e-3 * max(1, abs(b)), "\(what) \(a) is not \(b)", line: line)
}

private func copy(_ id: UUID, _ x: Double = 0, _ y: Double = 0, axis: RotationAxis = .z, degrees: Double = 0, pivot: SIMD3<Double>? = nil) -> Feature {
    Feature(operation: .transform(id, Placement(x: x, y: y, axis: axis, degrees: degrees, copy: true, pivot: pivot)))
}

private func solids(_ project: Project) throws -> [UUID: Body] {
    Dictionary(uniqueKeysWithValues: try Kernel.bodies(project).map { ($0.id, $0) })
}

/// Links `step` and requires the piece it was made on to end up as if edited directly, the equal ones with its volume, and the rest as they were.
@discardableResult
private func linked(_ features: [Feature], _ step: Feature, equal: Int, line: UInt = #line) throws -> Project {
    let before = Project(features: features), direct = Project(features: features + [step])
    let edited = before.features.contains { $0.id == step.id } ? before : direct
    let result = try edited.updatingCopies(of: step.id)
    let old = try solids(before), shown = try solids(direct), alone = shown[step.id]!, new = try solids(result.project)
    precondition(new.count == shown.count, "\(new.count) bodies, not \(shown.count)", line: line)
    let piece = new[result.piece]!
    near(piece.volume, alone.volume, "volume", line: line)
    for i in 0..<3 {
        near(piece.centroid[i], alone.centroid[i], "centroid", line: line)
        near(Double(piece.minimum[i]), Double(alone.minimum[i]), "minimum", line: line)
        near(Double(piece.maximum[i]), Double(alone.maximum[i]), "maximum", line: line)
    }
    let same = new.values.filter { abs($0.volume - alone.volume) < 1e-3 * alone.volume }
    precondition(same.count == equal, "\(same.count) equal pieces", line: line)
    let roots = result.project.originals
    precondition(same.allSatisfy { roots[$0.id] == roots[result.piece] }, line: line)
    for body in new.values where abs(body.volume - alone.volume) >= 1e-3 * alone.volume {
        precondition(old[body.id].map { abs($0.volume - body.volume) < 1e-3 && simd_length($0.centroid - body.centroid) < 1e-3 } == true, line: line)
    }
    return result.project
}

private func refused(_ features: [Feature], _ step: Feature, _ reason: String, line: UInt = #line) {
    do {
        _ = try Project(features: features + [step]).updatingCopies(of: step.id) { _ in .zero }
        fatalError("Accepted", line: line)
    } catch { precondition(error.localizedDescription.contains(reason), error.localizedDescription, line: line) }
}

private func checkLinking() throws {
    // Lopsided, so a wrong face, corner or side shows in the centroid.
    let box = Feature(operation: .box(30, 20, 10), name: "Motor", component: "Dron/Motores")
    let base = Feature(operation: .detail(box.id, Detail(kind: .chamfer, face: 0, edge: 1), 4))
    let a = copy(base.id, 50), b = copy(a.id, 0, 40), c = copy(base.id, 0, 40, degrees: 90)
    let around = copy(base.id, degrees: 90, pivot: [-40, -40, 0]), reflected = Feature(operation: .mirror(base.id, .yz, -30))
    let all = [box, base, a, b, c, around, reflected]
    let hole = Feature(operation: .hole(base.id, .xy, 22, 12, 4))
    var suppressedCopy = c
    suppressedCopy.suppressed = true
    try linked([box, base, a, suppressedCopy], hole, equal: 2)
    let project = try linked(all, hole, equal: 6)
    precondition(project.features.count == 8 && project.features.map(\.id) == [box, base, hole, a, b, c, around, reflected].map(\.id))
    precondition(project.components[around.id] == "Dron/Motores")
    let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
    let volumes = try solids(reopened).values.map(\.volume)
    precondition(volumes.count == 6 && volumes.allSatisfy { abs($0 - (6000 - 80 - 40 * Double.pi)) < 1e-3 }, "\(volumes)")

    // Something that grows one side must not drag the copies turned around their center.
    let mast = Feature(operation: .box(60, 4, 4)), fused = Feature(operation: .fuse(base.id, mast.id))
    let grown = try solids(linked(all + [mast], fused, equal: 6)), old = try solids(Project(features: all))
    near(Double(grown[c.id]!.minimum.x), Double(old[c.id]!.minimum.x))
    near(Double(grown[c.id]!.maximum.x), Double(old[c.id]!.maximum.x))

    // From any copy, by number for faces and edges, reflected ones included.
    for piece in [a, b, c, around, reflected] {
        // The engine takes the normal of the chamfer and of every reflected face backwards, so those have no direct result to compare.
        for face in [1, 2, 4, 5, 6, 7] as [UInt32] where piece.id != reflected.id {
            try linked(all, Feature(operation: .press(piece.id, face, 2)), equal: 6)
        }
        for edge in 1...15 as ClosedRange<UInt32> {
            try linked(all, Feature(operation: .detail(piece.id, Detail(kind: .fillet, face: 0, edge: edge), 1)), equal: 6)
        }
        try linked(all, Feature(operation: .detail(piece.id, Detail(kind: .shell, face: 6, edge: 0), 2)), equal: 6)
    }
    let pressed = try solids(Project(features: all + [Feature(id: hole.id, operation: .press(reflected.id, 6, 2))]).updatingCopies(of: hole.id).project)
    precondition(pressed.count == 6 && pressed.values.allSatisfy { abs($0.volume - 6440) < 1e-3 })

    // From a copy, in world coordinates.
    let placed = try solids(Project(features: all))
    // A reflected copy numbers its faces and edges like the original.
    for (points, numbers) in [(\Body.vertices, 0...6), (\Body.outlines, 1...15)] as [(KeyPath<Body, [FXVertex]>, ClosedRange<UInt32>)] {
        func bounds(_ body: Body, _ i: UInt32, flip: Bool) -> [Float] {
            let own = body[keyPath: points].filter { $0.face == i }.map { SIMD3(flip ? -60 - $0.x : $0.x, $0.y, $0.z) }
            let low = own.reduce(own[0], simd_min), high = own.reduce(own[0], simd_max)
            return [low.x, low.y, low.z, high.x, high.y, high.z]
        }
        for i in numbers {
            let plain = bounds(placed[base.id]!, i, flip: false), mirrored = bounds(placed[reflected.id]!, i, flip: true)
            precondition(zip(plain, mirrored).allSatisfy { abs($0 - $1) < 1e-3 }, "\(i) \(plain) \(mirrored)")
        }
    }
    func corner(_ piece: Feature) -> SIMD3<Double> { SIMD3<Double>(placed[piece.id]!.minimum) + [8, 7, 5] }
    for piece in [a, b, c, around] {
        let p = corner(piece)
        for (plane, u, v) in [(Plane.xy, p.x, p.y), (.xz, p.x, p.z), (.yz, p.y, p.z)] {
            try linked(all, Feature(operation: .hole(piece.id, plane, u, v, 3)), equal: 6)
        }
        var pattern = Drilling(u: p.x + 1, v: p.y + 1, diameter: 1, countersink: 1.5, columns: 3, rows: 2, pitchU: 3, pitchV: 5)
        try linked(all, Feature(operation: .drill(piece.id, pattern)), equal: 6)
        pattern.layout = .ring
        pattern.radius = 4
        pattern.angle = 20
        try linked(all, Feature(operation: .drill(piece.id, pattern)), equal: 6)
        let cutter = Feature(operation: .box(12, 3, 30)), there = Feature(operation: .transform(cutter.id, Placement(x: p.x - 9, y: p.y - 2, z: -5)))
        try linked(all + [cutter, there], Feature(operation: .cut(piece.id, there.id)), equal: 6)
        try linked(all + [cutter, there], Feature(operation: .common(piece.id, there.id)), equal: 6)
    }
    let q = corner(a), pin = Feature(operation: .cylinder(1, 30))
    let set = Feature(operation: .transform(pin.id, Placement(x: q.x, y: q.y, z: -5)))
    try linked(all + [pin, set], Feature(operation: .pattern(a.id, set.id, Repetition(count: 3, step: Placement(degrees: 40, pivot: [q.x + 6, q.y + 4, 0]), subtract: true))), equal: 6)
    let outline = Feature(operation: .polygon(PolygonSketch(support: SketchSupport(body: b.id, face: 6), vertices: [[-3, -2], [4, -2], [-3, 5]].map { SketchVertex(position: $0) })))
    try linked(all + [outline], Feature(operation: .relief(outline.id, 2, true)), equal: 6)

    // What cannot be carried over exactly says where to do it.
    refused(all, Feature(operation: .hole(reflected.id, .xy, -80, 10, 3)), "«Motor»")
    refused(all, Feature(operation: .hole(copy(base.id).id, .xy, 1, 1, 1)), "No hay otras")
    let tilted = copy(box.id, 60, axis: .x, degrees: 30), t = try solids(Project(features: [box, tilted]))[tilted.id]!.centroid
    refused([box, tilted], Feature(operation: .hole(tilted.id, .xy, t.x, t.y, 3)), "«Motor»")
    try linked([box, tilted], Feature(operation: .hole(tilted.id, .yz, t.y, t.z, 3)), equal: 2)
    refused(all, Feature(operation: .fuse(base.id, a.id)), "depende de una de las piezas")
    refused(all, copy(base.id, 3), "no cambia la forma")
    refused([box], Feature(operation: .hole(box.id, .xy, 5, 5, 2)), "No hay otras")

    // Moved and assembled pieces stay in the group, wherever the edit starts and whatever is built around them.
    let first = Feature(operation: .transform(base.id, Placement(x: -5, degrees: 90))), d = copy(first.id, 60), e = copy(first.id, 120)
    let moved = Feature(operation: .transform(d.id, Placement(y: 30, axis: .y, degrees: 180)))
    let floor = Feature(operation: .box(10, 10, 2)), mated = Feature(operation: .mate(floor.id, e.id, .z, 0))
    let lid = Feature(operation: .box(4, 4, 4)), closed = Feature(operation: .mate(first.id, lid.id, .z, 1))
    let assembled = [box, base, first, d, e, moved, floor, mated, lid, closed]
    precondition(Set([base, first, moved, mated].map { Project(features: assembled).originals[$0.id] }) == [base.id])
    let there = try solids(Project(features: assembled))
    for piece in [first, moved, mated] {
        let p = SIMD3<Double>(there[piece.id]!.minimum) + [7, 8, 5]
        try linked(assembled, Feature(operation: .hole(piece.id, .xy, p.x, p.y, 3)), equal: 3)
        try linked(assembled, Feature(operation: .detail(piece.id, Detail(kind: .fillet, face: 6, edge: 0), 1)), equal: 3)
    }
    // A later step that rested on the original follows it, unless the change needs that step.
    let plate = Feature(operation: .press(first.id, 2, 3)), raised = try linked(assembled.dropLast(2), plate, equal: 3)
    precondition(raised.features.count == assembled.count - 1)
    let higher = try Project(features: assembled + [plate]).updatingCopies(of: plate.id).project
    let lift = Double(try solids(higher)[closed.id]!.minimum.z - there[closed.id]!.minimum.z)
    near(lift, 3)
    let tight = Feature(operation: .mate(first.id, lid.id, .z, 0))
    try linked(assembled.dropLast() + [tight], Feature(operation: .fuse(first.id, tight.id)), equal: 3)

    // A piece changed on its own leaves the group, also when others come from it.
    func own(_ piece: Feature) -> Feature { Feature(operation: .detail(piece.id, Detail(kind: .shell, face: 6, edge: 0), 1)) }
    let chain = [box, base, a, b, c]
    precondition(Project(features: chain + [own(a)]).originals.values.filter { $0 == box.id }.count == 1)
    for alone in [base, a, b] {
        let changed = chain + [own(alone)], p = placed[c.id]!.centroid
        try linked(changed, Feature(operation: .hole(c.id, .xy, p.x, p.y, 3)), equal: 3)
        let rest = alone.id == a.id ? base : a
        try linked(changed, Feature(operation: .detail(rest.id, Detail(kind: .fillet, face: 6, edge: 0), 1)), equal: 3)
    }
    // The same when it had been moved first, or when the changed one hangs from the middle of a chain.
    let away = Feature(operation: .transform(base.id, Placement(y: 80))), swung = Feature(operation: .transform(a.id, Placement(z: 30, degrees: 45)))
    for (moved, piece) in [(away, c), (swung, b), (swung, base)] {
        try linked(chain + [moved, own(moved)], Feature(operation: .detail(piece.id, Detail(kind: .fillet, face: 0, edge: 9), 1)), equal: 3)
    }
    // What was built on the step before linking it stays on its piece.
    let cut = Feature(operation: .detail(a.id, Detail(kind: .fillet, face: 0, edge: 9), 1)), more = Feature(operation: .press(cut.id, 1, 2))
    let late = try solids(Project(features: chain + [cut, more]).updatingCopies(of: cut.id).project).mapValues(\.volume)
    precondition(late.count == 4 && late.values.filter { abs($0 - late[base.id, default: late[b.id]!]) < 1e-3 }.count == 3 && late[more.id]! > late[b.id]! + 200, "\(late)")
    try linked(chain + [own(a), own(c)], Feature(operation: .detail(b.id, Detail(kind: .fillet, face: 0, edge: 9), 1)), equal: 2)
    refused([box, base, reflected, Feature(operation: .mirror(base.id, .xz, -30)), own(base)],
            Feature(operation: .press(reflected.id, 6, 1)), "su reflejo")
}

private func operations(_ json: String) throws -> [AgentOperation] {
    try JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8))
}

@MainActor
private func checkLinkedAgent() async throws {
    let store = Workspace()
    let motors = try operations(#"""
        [{"type":"create_cylinder","resultRef":"m","name":"Motor","radiusMm":8,"heightMm":20},
         {"type":"set_component","target":"m","component":" Dron /  Motores\n"},
         {"type":"transform","target":"m","resultRef":"n","name":"Motor 1","dxMm":85,"dyMm":0,"dzMm":10,"axis":"Z","degrees":0,"copy":false},
         {"type":"pattern_copies","target":"n","name":"Motor","count":4,"dxMm":0,"dyMm":0,"dzMm":0,"axis":"Z","degrees":90,"pivotMm":[0,0,0]},
         {"type":"create_box","resultRef":"x","name":"Base","widthMm":10,"lengthMm":10,"heightMm":2}]
        """#)
    func approve(_ list: [AgentOperation]) async throws -> [String] {
        let (plan, changes) = try await store.proposeChat(list, title: "Prueba", from: store.chatSnapshot)
        store.resolveChat(plan.id, approve: true)
        return changes
    }
    let changes = try await approve(motors)
    precondition(changes.contains { $0.contains("Dron/Motores") })
    precondition(Set(store.project.components.values) == ["Dron/Motores"] && store.bodies.count == 5)
    let state = try JSONSerialization.jsonObject(with: Data(store.chatContext.utf8)) as! [String: Any]
    let listed = state["bodies"] as! [[String: Any]]
    precondition(listed.filter { $0["component"] as? String == "Dron/Motores" }.count == 4)
    precondition(listed.filter { $0["original"] as? String == store.project.features[0].id.uuidString }.count == 4)
    precondition(listed.last!["component"] == nil && listed.last!["original"] == nil)

    // Two steps on a copy: the names keep meaning the piece being worked on.
    let copy = store.bodies[1], c = copy.centroid
    _ = try await approve(operations(#"""
        [{"type":"through_hole","target":"\#(copy.id)","resultRef":"h","name":"Eje","xMm":\#(c.x),"yMm":\#(c.y),"diameterMm":4,"axis":"+Z"},
         {"type":"update_copies","target":"h"},
         {"type":"through_hole","target":"h","resultRef":"i","name":"Prisionero","xMm":\#(c.x),"yMm":\#(c.z),"diameterMm":2,"axis":"+Y"},
         {"type":"update_copies","target":"i"}]
        """#))
    let volumes = store.bodies.map(\.volume).sorted()
    precondition(volumes.count == 5 && volumes[4] - volumes[1] < 1e-3 && volumes[1] < 256 * Double.pi * 5 - 200, "\(volumes)")
    let steps = store.project.features.count
    let rows = HistoryRow.rows(store.project.features, bodies: Set(store.bodies.map(\.id)), expanded: [])
    precondition(Set(rows.map(\.id)).count == rows.count)

    let long = String(repeating: "a", count: 61), body = store.bodies[0].id
    for (bad, reason) in [
        (#"{"type":"set_component","target":"\#(body)","component":""}"#, "niveles"),
        (#"{"type":"set_component","target":"\#(body)","component":"Dron//Motores"}"#, "niveles"),
        (#"{"type":"set_component","target":"\#(body)","component":"a/b/c/d/e"}"#, "niveles"),
        (#"{"type":"set_component","target":"\#(body)","component":"\#(long)"}"#, "niveles"),
        (#"{"type":"set_component","target":"\#(body)"}"#, "falta component"),
        (#"{"type":"set_component","target":"\#(UUID())","component":"Dron"}"#, "ninguna operación"),
        (#"{"type":"update_copies","target":"nada"}"#, "no es un id"),
        (#"{"type":"update_copies"}"#, "falta target"),
        (#"{"type":"update_copies","target":"\#(UUID())"}"#, "ninguna operación"),
        (#"{"type":"update_copies","target":"\#(body)"}"#, "no cambia la forma")
    ] {
        do { _ = try await approve(operations("[\(bad)]")); fatalError("Accepted: \(bad)") }
        catch { precondition(error.localizedDescription.contains(reason), error.localizedDescription) }
        precondition(store.project.features.count == steps && !store.busy && !store.hasProposal)
    }
}

@MainActor
func checkLinkedCopies() async throws {
    try checkLinking()
    try await checkLinkedAgent()

    let store = Workspace()
    func settle(line: UInt = #line) async throws {
        while store.busy { try await Task.sleep(for: .milliseconds(5)) }
        precondition(store.issue == nil, store.issue ?? "", line: line)
    }
    let motor = Feature(operation: .cylinder(5, 20)), copies = (1...3).map { copy(motor.id, 20 * Double($0)) }
    for feature in [motor] + copies { store.apply(feature); try await settle() }
    precondition(store.equalPieces(motor.id).count == 4 && store.reach(of: copy(motor.id)) == nil)
    precondition(store.reach(of: Feature(operation: .transform(motor.id, Placement(x: 1)))) == nil && store.reach(of: motor) == nil)

    let before = store.project.features.map(\.operation), hole = Feature(operation: .hole(copies[1].id, .xy, 40, 0, 4))
    let full = 500 * Double.pi, drilled = 420 * Double.pi
    func holes(_ bodies: [Body]) -> Int { bodies.filter { abs($0.volume - drilled) < 1 }.count }
    precondition(store.reach(of: hole)! == (4, nil))
    store.previewFeature(hole)
    try await settle()
    precondition(holes(store.featurePreview!) == 4 && store.featurePreview!.count == 4)
    store.apply(hole)
    try await settle()
    precondition(holes(store.bodies) == 4 && store.selectionIDs == [copies[1].id])
    store.moveHistory(back: true)
    try await settle()
    precondition(store.project.features.map(\.operation) == before && store.bodies.allSatisfy { abs($0.volume - full) < 1 })
    store.moveHistory(back: false)
    try await settle()
    precondition(holes(store.bodies) == 4)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    store.save(to: file)
    try await settle()
    store.open(from: file)
    try await settle()
    precondition(holes(store.bodies) == 4 && store.equalPieces(copies[0].id).count == 4)

    // «Solo esta», in the preview and applied.
    let solo = Feature(operation: .hole(copies[2].id, .xz, 60, 10, 4))
    store.soloStep = solo.id
    store.previewFeature(solo)
    try await settle()
    precondition(holes(store.featurePreview!) == 3)
    store.apply(solo)
    try await settle()
    precondition(holes(store.bodies) == 3 && store.selectionIDs == [solo.id] && store.equalPieces(solo.id) == [solo.id])
    precondition(store.equalPieces(copies[0].id).count == 3)

    // A union with its own copy cannot reach the others, so it stays on the piece.
    let own = Feature(operation: .fuse(copies[0].id, copies[1].id))
    precondition(store.reach(of: own)?.issue != nil)
    let revision = store.revision, count = store.project.features.count
    do { _ = try Project(features: store.project.features + [own]).updatingCopies(of: own.id); fatalError("Accepted") } catch {}
    precondition(store.revision == revision && store.project.features.count == count)
    print("Linked copies, edits from a copy, solo steps, components and update_copies passed.")
}
