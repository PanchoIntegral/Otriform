import AppKit
import simd
import SwiftUI

/// Phase 29, first delivery: a radius that goes from one end to the other and a chamfer with a distance on each face.
@MainActor
func checkSolidDetails() async throws {
    let lack = 1 - Double.pi / 4
    func expect(_ condition: Bool, _ message: String) { precondition(condition, "Detalles: \(message)") }
    func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.05) -> Bool { abs(a - b) <= tolerance }

    let box = Feature(operation: .box(60, 40, 10))
    let plain = try Kernel.bodies(Project(features: [box]))[0]
    let low = SIMD3<Double>(plain.minimum), high = SIMD3<Double>(plain.maximum)
    /// The edge of `body` between two points.
    func edge(_ body: Body, _ a: SIMD3<Double>, _ b: SIMD3<Double>) -> UInt32 {
        let middle = SIMD3<Float>((a + b) / 2)
        guard let found = body.nearestEdge(to: middle, within: 0.01) else { fatalError("Edge not found") }
        return found
    }
    /// Area of the flat face on the plane where `axis` is `value`.
    func area(_ body: Body, _ axis: Int, _ value: Double) -> Double {
        var total = 0.0
        for i in stride(from: 0, to: body.vertices.count, by: 3) {
            let p = body.vertices[i...i+2].map { SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z)) }
            if p.allSatisfy({ abs($0[axis] - value) < 0.001 }) { total += simd_length(simd_cross(p[1] - p[0], p[2] - p[0])) / 2 }
        }
        return total
    }
    /// What is left of a 40 x 10 end with this radius.
    func end(_ radius: Double) -> Double { 400 - radius * radius * lack }
    let start = [low.x, low.y, high.z]
    let front = edge(plain, [low.x, low.y, high.z], [high.x, low.y, high.z])
    let top = plain.vertices.first { v in v.z == Float(high.z) && stride(from: 0, to: plain.vertices.count, by: 3).contains { i in
        plain.vertices[i].face == v.face && plain.vertices[i...i+2].allSatisfy { $0.z == Float(high.z) } } }!.face + 1

    var fillet = Detail(kind: .variableFillet, face: 0, edge: front)
    (fillet.second, fillet.startMm) = (5, start)
    var chamfer = Detail(kind: .asymmetricChamfer, face: 0, edge: front)
    (chamfer.second, chamfer.anchorNumber) = (4, top)
    let round = Feature(operation: .detail(box.id, fillet, 2)), bevel = Feature(operation: .detail(box.id, chamfer, 2))

    func open(_ project: Project) throws -> (project: Project, bodies: [Body], stops: [UUID: StepStop]) { try Kernel.regenerate(project) }
    var rounded = try open(Project(features: [box, round]))
    var bevelled = try open(Project(features: [box, bevel]))
    guard case .detail(_, let pinned, _) = rounded.project.features[1].operation else { fatalError() }
    expect(pinned.anchor != nil && pinned.startMm == nil && pinned.edgeReference != nil, "the start is kept by names")
    expect(near(rounded.bodies[0].volume, 24000 - 780 * lack) && rounded.bodies[0].isClosedMesh(), "variable fillet volume")
    expect(near(area(rounded.bodies[0], 0, low.x), end(2)) && near(area(rounded.bodies[0], 0, high.x), end(5)), "each radius at its end")
    expect(near(bevelled.bodies[0].volume, 23760, 0.01) && near(area(bevelled.bodies[0], 2, high.z), 2280, 0.01)
           && near(area(bevelled.bodies[0], 1, low.y), 360, 0.01), "each distance on its face")

    // The same document opens again, and encodes the same twice.
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    for saved in [rounded.project, bevelled.project] {
        let data = try encoder.encode(saved), read = try JSONDecoder().decode(Project.self, from: data)
        let second = try encoder.encode(read)
        expect(read.features.map(\.operation) == saved.features.map(\.operation) && second == data && saved.schemaVersion == Project.currentVersion, "stable file")
        expect(near(try open(read).bodies[0].volume, try open(saved).bodies[0].volume, 0.001), "reopened")
    }

    // Longer, shorter, too low for the radius and back.
    func resized(_ project: Project, _ x: Double, _ z: Double) throws -> (project: Project, bodies: [Body], stops: [UUID: StepStop]) {
        var next = project
        next.features[0].operation = .box(x, 40, z)
        return try Kernel.regenerate(next, from: project, needed: [box.id])
    }
    for (x, rounding, bevelling) in [(80.0, 31776.81409, 31680.0), (40, 15888.40704, 15840), (60, 23832.61057, 23760)] {
        rounded = try resized(rounded.project, x, 10)
        bevelled = try resized(bevelled.project, x, 10)
        expect(near(rounded.bodies[0].volume, rounding) && near(bevelled.bodies[0].volume, bevelling, 0.01), "length \(x)")
        expect(near(area(rounded.bodies[0], 0, Double(rounded.bodies[0].minimum.x)), end(2)), "the first radius stays at its end")
        expect(near(area(bevelled.bodies[0], 2, Double(bevelled.bodies[0].maximum.z)), x * 38, 0.01), "the first distance stays on top")
    }
    var lowered = rounded.project
    lowered.features[0].operation = .box(60, 40, 4)
    let stopped = try Kernel.regenerate(lowered, from: rounded.project)
    expect(stopped.stops[round.id] != nil && near(stopped.bodies[0].volume, 9600, 0.01), "too low for the radius")
    var raised = stopped.project
    raised.features[0].operation = .box(60, 40, 10)
    expect(near(try open(raised).bodies[0].volume, 24000 - 780 * lack), "and back")

    // Turned and reflected bodies keep each measure on the same physical side.
    let turn = Feature(operation: .transform(box.id, Placement(degrees: 0)))
    let turnedBody = try Kernel.bodies(Project(features: [box, turn]))[0]
    var onTurned = fillet
    onTurned.edge = edge(turnedBody, [low.x, low.y, high.z], [high.x, low.y, high.z])
    var turned = try open(Project(features: [box, turn, Feature(operation: .detail(turn.id, onTurned, 2))]))
    var quarter = turned.project
    quarter.features[1].operation = .transform(box.id, Placement(degrees: 90))
    turned = try Kernel.regenerate(quarter, from: turned.project, needed: [turn.id])
    let after = turned.bodies[0]
    expect(turned.stops.isEmpty && near(area(after, 1, Double(after.minimum.y)), end(2)) && near(area(after, 1, Double(after.maximum.y)), end(5)), "turned")
    let mirror = Feature(operation: .mirror(box.id, .yz, 100))
    let image = try Kernel.bodies(Project(features: [box, mirror]))[1]
    var onImage = fillet
    let near200 = Double(image.maximum.x), near140 = Double(image.minimum.x)
    onImage.edge = edge(image, [near140, low.y, high.z], [near200, low.y, high.z])
    onImage.startMm = [near200, low.y, high.z]
    let reflected = try open(Project(features: [box, mirror, Feature(operation: .detail(mirror.id, onImage, 2))])).bodies.last!
    expect(near(area(reflected, 0, near200), end(2)) && near(area(reflected, 0, near140), end(5)), "reflected")

    // Linked copies get the same detail with the same sides.
    let copy = Feature(operation: .transform(box.id, Placement(x: 100, copy: true)))
    for (step, volume) in [(round, 24000 - 780 * lack), (bevel, 23760)] {
        let base = try open(Project(features: [box, copy, step])).project
        let shared = try open(try base.updatingCopies(of: step.id).project)
        expect(shared.bodies.count == 2 && shared.stops.isEmpty && shared.bodies.allSatisfy { near($0.volume, volume) }, "linked copies")
        if volume > 23800 {
            for body in shared.bodies { expect(near(area(body, 0, Double(body.minimum.x)), end(2)), "linked copies keep the start") }
        }
    }

    // A step before that cuts off the starting corner stops the detail until the start is chosen again.
    let upright = edge(plain, [low.x, low.y, low.z], [low.x, low.y, high.z])
    var cut = rounded.project
    cut.features.insert(Feature(operation: .detail(box.id, Detail(kind: .chamfer, face: 0, edge: upright), 3)), at: 1)
    cut.features[2].operation = try cut.features[2].operation.replacing(box.id, with: cut.features[1].id)
    let lost = try Kernel.regenerate(cut, from: rounded.project)
    expect(lost.stops[round.id]?.cause == .ambiguous, "the start is gone: \(lost.stops)")
    let shortened = lost.bodies[0], newEdge = edge(shortened, [low.x + 3, low.y, high.z], [high.x, low.y, high.z])
    guard var repaired = lost.project.features[2].repaired(body: cut.features[1].id, face: nil, edge: newEdge),
          case .detail(let on, var again, let size) = repaired.operation else { fatalError("Not repairable") }
    expect(again.anchor == nil && again.anchorNumber == nil, "the start is asked again")
    again.startMm = [low.x + 3, low.y, high.z]
    repaired.operation = .detail(on, again, size)
    var fixed = lost.project
    fixed.features[2] = repaired
    let mended = try open(fixed)
    expect(mended.stops.isEmpty && near(area(mended.bodies[0], 0, high.x), end(5)), "repaired")

    // Formulas and configurations drive both measures.
    var variables = rounded.project
    variables.variables = "a = 2 mm\nb = 5 mm"
    variables.features[1].formulas = ["size": "a", "size2": "b"]
    variables = try variables.configured(.create("Fina"))
    variables = try variables.configured(.create("Gruesa"))
    variables.variables = "a = 3 mm\nb = 3 mm"
    let thick = try open(variables)
    expect(near(thick.bodies[0].volume, 24000 - 60 * 9 * lack), "formulas")
    let thin = try open(try thick.project.configured(.activate("Fina")))
    expect(near(thin.bodies[0].volume, 24000 - 780 * lack), "configurations")

    // What a document must have.
    for broken in [(0, 0), (1, 0), (2, 0)].map({ item -> Project in
        var next = rounded.project
        guard case .detail(let body, var detail, let size) = next.features[1].operation else { fatalError() }
        if item.0 == 0 { detail.second = nil }
        if item.0 == 1 { (detail.anchor, detail.anchorNumber) = (nil, nil) }
        if item.0 == 2 { (detail.edge, detail.edgeReference) = (0, nil) }
        next.features[1].operation = .detail(body, detail, size)
        return next
    }) {
        let refused: Bool
        do { refused = try !open(broken).stops.isEmpty } catch { refused = true }
        expect(refused, "incomplete detail accepted")
    }

    // The window: preview, one step of undo, and the same solid as a full calculation.
    let store = Workspace()
    func wait() async throws { while store.busy { try await Task.sleep(for: .milliseconds(10)) } }
    store.apply(box)
    try await wait()
    for (step, volume) in [(round, 24000 - 780 * lack), (bevel, 23760)] {
        store.previewFeature(step)
        try await wait()
        expect(near(store.featurePreview?.first?.volume ?? 0, volume) && store.project.features.count == 1, "preview \(store.issue ?? "")")
        store.apply(step)
        try await wait()
        let full = try Kernel.bodies(store.project)[0].volume
        expect(store.issue == nil && near(store.bodies[0].volume, volume) && near(full, volume), "applied \(store.issue ?? "")")
        let step3D = try Kernel.export(store.project, body: step.id, stl: false, deflection: 0.05)
        let imported = try Kernel.importSTEP(step3D)
        expect(near(try Kernel.bodies(Project(features: [Feature(operation: .imported(imported))]))[0].volume, volume), "STEP")
        var edit = store.project.features[1]
        guard case .detail(let body, var detail, let size) = edit.operation else { fatalError() }
        detail.second = 20
        edit.operation = .detail(body, detail, size)
        let revision = store.revision
        store.apply(edit)
        try await wait()
        expect(store.issue != nil && store.revision == revision && near(store.bodies[0].volume, volume), "a bad measure changes nothing")
        store.issue = nil
        store.moveHistory(back: true)
        try await wait()
        expect(store.project.features.count == 1 && near(store.bodies[0].volume, 24000, 0.001), "one undo")
    }

    // The editor picks a start on its own, and says where each end is for the marks in the view.
    for (kind, names, count) in [(DetailKind.variableFillet, ["Inicio", "Fin"], 0), (.asymmetricChamfer, ["A", "B"], 2)] {
        var draft = Detail(kind: kind, face: 0, edge: front)
        draft.second = 2
        var shown: [ViewportMark] = []
        var previewed: Feature?
        let editor = EditFields(feature: Feature(operation: .detail(box.id, draft, 1)), sketch: nil, isNew: true, bodies: store.bodies, variables: nil,
                                canPreview: true, canApply: true, reach: store.reach, soloStep: .constant(nil), preview: { previewed = $0 },
                                invalidatePreview: {}, findSides: store.sides, mark: { shown = $0 }) { _ in }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: editor)
        window.orderBack(nil)
        for _ in 0..<300 where shown.count != 2 || previewed == nil { try await Task.sleep(for: .milliseconds(10)) }
        window.close()
        expect(shown.map(\.text) == names, "marks \(shown)")
        guard case .detail(_, let chosen, _)? = previewed?.operation, chosen.anchorNumber != nil else { fatalError("No start was chosen") }
        if count == 0 { expect(abs(shown[0].at.x - shown[1].at.x) == Float(high.x - low.x), "one mark at each end") }
    }

    // Proposals of the assistant and MCP.
    func proposal(_ project: Project, _ json: String) throws -> Project {
        try project.applying(JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8)))
    }
    let base = Project(features: [box]), id = box.id.uuidString
    let point = "[\(low.x),\(low.y),\(high.z)]"
    let asked = try open(try proposal(base, #"""
        [{"type":"variable_fillet","target":"\#(id)","edgeNumber":\#(front),"startMm":\#(point),"radiusMm":2,"endRadiusMm":5,"resultRef":"r","name":"Canto"}]
        """#))
    expect(near(asked.bodies[0].volume, 24000 - 780 * lack), "proposed fillet")
    let step = asked.project.features[1].id.uuidString
    let wider = try open(try proposal(asked.project, #"[{"type":"set_parameter","featureId":"\#(step)","parameter":"endRadius","valueMm":2}]"#))
    expect(near(wider.bodies[0].volume, 24000 - 240 * lack), "set_parameter on the second measure")
    let linked = try open(try proposal(asked.project, #"""
        [{"type":"set_variables","variables":"c = 2 mm"},{"type":"set_formula","target":"\#(step)","parameter":"size2","expression":"c"}]
        """#))
    expect(near(linked.bodies[0].volume, 24000 - 240 * lack), "formula on the second measure")
    expect(asked.project.features[1].agentView.parameters["endRadius"] == 5, "the summary gives both")
    let bevelAsked = try open(try proposal(base, #"""
        [{"type":"asymmetric_chamfer","target":"\#(id)","edgeNumber":\#(front),"faceNumber":\#(top),"distanceMm":2,"distance2Mm":4,"resultRef":"c","name":"Bisel"}]
        """#))
    expect(near(bevelAsked.bodies[0].volume, 23760, 0.01), "proposed chamfer")
    for (bad, why) in [
        (#"{"type":"variable_fillet","target":"\#(id)","edgeNumber":\#(front),"startMm":[0,0,99],"radiusMm":2,"endRadiusMm":5,"resultRef":"x","name":""}"#, "a point that is no end"),
        (#"{"type":"asymmetric_chamfer","target":"\#(id)","edgeNumber":\#(front),"faceNumber":99,"distanceMm":2,"distance2Mm":4,"resultRef":"x","name":""}"#, "a face elsewhere")] {
        let refused: Bool
        do { refused = try !open(try proposal(base, "[\(bad)]")).stops.isEmpty } catch { refused = true }
        expect(refused, why)
    }
    print("Variable fillet and two-distance chamfer: geometry, references, copies, repair, formulas, undo, STEP and proposals passed.")
}
