import AppKit
import simd
import SwiftUI

/// Phase 29, second delivery: the walls of a part tilt about a face that keeps its size.
@MainActor
func checkDraft() async throws {
    func expect(_ condition: Bool, _ message: String) { precondition(condition, "Desmoldeo: \(message)") }
    func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.03) -> Bool { abs(a - b) <= tolerance }
    func open(_ project: Project) throws -> (project: Project, bodies: [Body], stops: [UUID: StepStop]) { try Kernel.regenerate(project) }
    let d = 10 * tan(3 * Double.pi / 180), inward = 24000 - 1000 * d + 40 * d * d / 3, outward = 24000 + 1000 * d + 40 * d * d / 3

    let box = Feature(operation: .box(60, 40, 10))
    let plain = try Kernel.bodies(Project(features: [box]))[0]
    let bottom = plain.faceNumbers.first { plain.face($0)!.normal.z < -0.9 }!
    let top = plain.faceNumbers.first { plain.face($0)!.normal.z > 0.9 }!
    let walls = plain.walls(beside: bottom)
    expect(walls.count == 4 && !walls.contains(top), "the walls around the base \(walls)")

    var detail = Detail(kind: .draft, face: bottom, edge: 0)
    detail.walls = walls.map { Wall(face: $0) }
    let step = Feature(operation: .detail(box.id, detail, 3))
    var drafted = try open(Project(features: [box, step]))
    guard case .detail(_, let pinned, _) = drafted.project.features[1].operation else { fatalError() }
    expect(pinned.faceReference != nil && pinned.walls?.allSatisfy { $0.reference != nil } == true, "kept by names")
    expect(near(drafted.bodies[0].volume, inward) && drafted.bodies[0].isClosedMesh() && drafted.project.schemaVersion == Project.currentVersion, "volume")

    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data = try encoder.encode(drafted.project)
    let read = try JSONDecoder().decode(Project.self, from: data)
    let again = try encoder.encode(read)
    let reopened = try open(read).bodies[0].volume
    expect(again == data && near(reopened, inward), "reopened")

    // A change before it keeps the same walls; the angle can change without choosing them again.
    var longer = drafted.project
    longer.features[0].operation = .box(80, 40, 10)
    drafted = try Kernel.regenerate(longer, from: drafted.project, needed: [box.id])
    expect(near(drafted.bodies[0].volume, 32000 - 1200 * d + 40 * d * d / 3), "length 80 \(drafted.bodies[0].volume)")
    var variables = drafted.project
    variables.features[0].operation = .box(60, 40, 10)
    variables.variables = "a = 3 deg"
    variables.features[1].formulas = ["angle": "a"]
    variables = try variables.configured(.create("Poco"))
    variables = try variables.configured(.create("Mucho"))
    variables.variables = "a = 6 deg"
    let steep = try open(variables)
    let e = 10 * tan(6 * Double.pi / 180)
    expect(near(steep.bodies[0].volume, 24000 - 1000 * e + 40 * e * e / 3), "formula \(steep.bodies[0].volume)")
    let v1 = try open(try steep.project.configured(.activate("Poco"))).bodies[0].volume
    expect(near(v1, inward), "configurations")

    // Too steep to close stops the step, and it works again with a smaller angle.
    var folded = try open(Project(features: [box, step])).project
    let good = folded
    folded.features[1].operation = .detail(box.id, detail, 70)
    let stopped = try Kernel.regenerate(folded, from: good)
    expect(stopped.stops[step.id] != nil && near(stopped.bodies[0].volume, 24000, 0.001), "impossible angle")

    let wall = walls[0]
    // A wall that stops existing stops the draft, and choosing the walls again repairs it.
    let hole = Feature(operation: .hole(box.id, .xy, 30, 20, 10))
    let holed = try Kernel.bodies(Project(features: [box, hole]))[0]
    let base = holed.faceNumbers.first { holed.face($0)!.normal.z < -0.9 }!
    var around = Detail(kind: .draft, face: base, edge: 0)
    around.walls = holed.walls(beside: base).map { Wall(face: $0) }
    expect(around.walls!.count == 5, "the hole is a wall too")
    let all = try open(Project(features: [box, hole, Feature(operation: .detail(hole.id, around, 3))])).project
    var filled = all
    filled.features[2].operation = try filled.features[2].operation.replacing(hole.id, with: box.id)
    filled.features.remove(at: 1)
    let lost = try Kernel.regenerate(filled, from: all)
    let mine = filled.features[1].id
    expect(lost.stops[mine]?.cause == .lost, "a lost wall stops the step \(lost.stops)")
    var mended = lost.project
    guard case .detail(let on, var again, let size) = mended.features[1].operation else { fatalError() }
    again.walls = try Kernel.bodies(Project(features: [box]))[0].walls(beside: again.face).map { Wall(face: $0) }
    mended.features[1].operation = .detail(on, again, size)
    let repaired = try open(mended)
    let volume = repaired.bodies[0].volume
    expect(repaired.stops.isEmpty && near(volume, inward), "repaired \(volume) \(repaired.stops)")

    // Linked copies take the same walls.
    let copy = Feature(operation: .transform(box.id, Placement(x: 100, copy: true)))
    let shared = try open(try open(Project(features: [box, copy, step])).project.updatingCopies(of: step.id).project)
    expect(shared.bodies.count == 2 && shared.stops.isEmpty && shared.bodies.allSatisfy { near($0.volume, inward) }, "linked copies")

    // The window: preview, apply, one undo, STEP.
    let store = Workspace()
    func wait() async throws { while store.busy { try await Task.sleep(for: .milliseconds(10)) } }
    store.apply(box)
    try await wait()
    store.previewFeature(step)
    try await wait()
    expect(near(store.featurePreview?.first?.volume ?? 0, inward) && store.project.features.count == 1, "preview \(store.issue ?? "")")
    store.apply(step)
    try await wait()
    expect(store.issue == nil && near(store.bodies[0].volume, inward), "applied \(store.issue ?? "")")
    let imported = try Kernel.importSTEP(try Kernel.export(store.project, body: step.id, stl: false, deflection: 0.05))
    let v2 = try Kernel.bodies(Project(features: [Feature(operation: .imported(imported))]))[0].volume
    expect(near(v2, inward), "STEP")
    store.moveHistory(back: true)
    try await wait()
    expect(store.project.features.count == 1 && near(store.bodies[0].volume, 24000, 0.001), "one undo")

    // The editor says which faces are walls and where the part leaves the mould, and a click adds or removes one.
    var shown: [ViewportMark] = []
    func editor(_ click: FaceClick?) -> EditFields {
        EditFields(feature: step, sketch: nil, isNew: true, bodies: store.bodies, variables: nil, canPreview: true, canApply: true,
                   reach: store.reach, soloStep: .constant(nil), preview: { _ in }, invalidatePreview: {}, findSides: store.sides,
                   mark: { shown = $0 }, click: click) { _ in }
    }
    let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: editor(nil))
    window.contentView = host
    window.orderBack(nil)
    func settle(_ count: Int) async throws { for _ in 0..<300 where shown.count != count { try await Task.sleep(for: .milliseconds(10)) } }
    try await settle(6)
    expect(shown.count == 6 && shown.last?.text == "Extracción" && shown.last!.at.z > shown.last!.from!.z, "marks \(shown)")
    host.rootView = editor(FaceClick(face: wall, count: 1))
    try await settle(5)
    expect(!shown.contains { $0.text == "Pared \(wall)" }, "a click removes a wall \(shown)")
    host.rootView = editor(FaceClick(face: wall, count: 2))
    try await settle(6)
    expect(shown.contains { $0.text == "Pared \(wall)" }, "and adds it again")
    window.close()

    // Proposals of the assistant and MCP.
    func proposal(_ inwardly: Bool, _ faces: [UInt32]) throws -> Project {
        let json = #"[{"type":"draft_faces","target":"\#(box.id.uuidString)","resultRef":"m","name":"Molde","neutralFaceNumber":\#(bottom),"faceNumbers":\#(faces),"angleDegrees":3,"inward":\#(inwardly)}]"#
        return try Project(features: [box]).applying(JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8)))
    }
    let v3 = try open(try proposal(true, walls)).bodies[0].volume
    expect(near(v3, inward), "proposal")
    let v4 = try open(try proposal(false, walls)).bodies[0].volume
    expect(near(v4, outward), "outward proposal")
    for bad in [[], [bottom], [walls[0], walls[0]], [99]] as [[UInt32]] {
        let refused: Bool
        do { refused = try !open(try proposal(true, bad)).stops.isEmpty } catch { refused = true }
        expect(refused, "bad walls accepted \(bad)")
    }
    let asked = try open(try proposal(true, walls)).project
    let change = #"[{"type":"set_parameter","featureId":"\#(asked.features[1].id.uuidString)","parameter":"angle","valueMm":6}]"#
    let changed = try open(try asked.applying(JSONDecoder().decode([AgentOperation].self, from: Data(change.utf8))))
    expect(near(changed.bodies[0].volume, 24000 - 1000 * e + 40 * e * e / 3), "set_parameter")
    print("Draft angle: walls, neutral face, references, copies, formulas, undo, STEP, editor and proposals passed.")
}
