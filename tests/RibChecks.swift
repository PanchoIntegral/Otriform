import AppKit
import simd
import SwiftUI

/// Phase 29, third delivery: a wall along an open path, joined to the body.
@MainActor
func checkRib() async throws {
    func expect(_ condition: Bool, _ message: String) { precondition(condition, "Nervadura: \(message)") }
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 0.01 }
    func open(_ project: Project) throws -> (project: Project, bodies: [Body], stops: [UUID: StepStop]) { try Kernel.regenerate(project) }
    func path(_ points: [SIMD2<Double>]) -> Feature {
        Feature(operation: .polygon(PolygonSketch(openPath: true, vertices: points.map { SketchVertex(position: [$0.x, $0.y]) })))
    }

    let box = Feature(operation: .box(60, 40, 5))
    let plain = try Kernel.bodies(Project(features: [box]))[0]
    let top = plain.faceNumbers.first { plain.face($0)!.normal.z > 0.9 }!
    // 40 mm long, measured from the centre of the top face.
    let line = path([[-20, 0], [20, 0]])
    var detail = Detail(kind: .rib, face: top, edge: 0)
    (detail.path, detail.second) = (line.id, 10)
    let rib = Feature(operation: .detail(box.id, detail, 2))
    let ribbed = try open(Project(features: [box, line, rib]))
    let first = ribbed.bodies.first { $0.id == rib.id }!
    expect(near(first.volume, 12800) && first.isClosedMesh() && ribbed.bodies.count == 1 && ribbed.project.schemaVersion == Project.currentVersion,
           "volume \(first.volume) \(ribbed.bodies.count)")
    guard case .detail(_, let pinned, _) = ribbed.project.features[2].operation else { fatalError() }
    expect(pinned.faceReference != nil, "the support is kept by name")
    expect(rib.operation.inputs == [box.id, line.id], "both are inputs")

    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data = try encoder.encode(ribbed.project)
    let read = try JSONDecoder().decode(Project.self, from: data)
    let again = try encoder.encode(read)
    let reopened = try open(read).bodies.last!.volume
    expect(again == data && near(reopened, 12800), "reopened")

    // Changing the path, the measures or the base moves the wall.
    var longer = ribbed.project
    longer.features[1].operation = path([[-25, 0], [25, 0]]).operation
    let moved = try Kernel.regenerate(longer, from: ribbed.project).bodies.last!.volume
    expect(near(moved, 13000), "a longer path \(moved)")
    var thick = ribbed.project
    thick.variables = "t = 3 mm\nh = 10 mm"
    thick.features[2].formulas = ["thickness": "t", "height": "h"]
    thick = try thick.configured(.create("Gruesa"))
    thick = try thick.configured(.create("Alta"))
    thick.variables = "t = 2 mm\nh = 20 mm"
    let tall = try open(thick).bodies.last!.volume
    let wide = try open(try thick.configured(.activate("Gruesa"))).bodies.last!.volume
    expect(near(tall, 13600) && near(wide, 13200), "formulas and configurations \(tall) \(wide)")

    // Without anything above, up to contact stops the step, and it works again with a height.
    var endless = ribbed.project
    var bare = detail
    bare.second = nil
    endless.features[2].operation = .detail(box.id, bare, 2)
    let stopped = try Kernel.regenerate(endless, from: ribbed.project)
    expect(stopped.stops[rib.id] != nil, "nothing to stop it")

    // Removing the path stops the rib instead of inventing one.
    var closed = ribbed.project
    closed.features[1].operation = .polygon(PolygonSketch(vertices: [[0, 0], [10, 0], [0, 10]].map { SketchVertex(position: $0) }))
    expect(try! Kernel.regenerate(closed, from: ribbed.project).stops[rib.id] != nil, "a closed profile is not a path")

    // Linked copies get the same wall.
    let copy = Feature(operation: .transform(box.id, Placement(x: 100, copy: true)))
    let both = try open(Project(features: [box, copy, line, rib])).project
    let shared = try open(try both.updatingCopies(of: rib.id).project)
    expect(shared.bodies.count == 2 && shared.stops.isEmpty && shared.bodies.allSatisfy { near($0.volume, 12800) }, "linked copies")

    // The window: preview, apply, one undo, STEP.
    let store = Workspace()
    func wait() async throws { while store.busy { try await Task.sleep(for: .milliseconds(10)) } }
    store.apply(box)
    try await wait()
    store.apply(line)
    try await wait()
    store.previewFeature(rib)
    try await wait()
    let previewed = store.featurePreview?.last?.volume ?? 0
    expect(near(previewed, 12800) && store.project.features.count == 2, "preview \(store.issue ?? "") \(previewed)")
    store.apply(rib)
    try await wait()
    expect(store.issue == nil && near(store.bodies.last!.volume, 12800), "applied \(store.issue ?? "")")
    let step = try Kernel.export(store.project, body: rib.id, stl: false, deflection: 0.05)
    let imported = try Kernel.importSTEP(step)
    let exported = try Kernel.bodies(Project(features: [Feature(operation: .imported(imported))]))[0].volume
    expect(near(exported, 12800), "STEP")
    store.moveHistory(back: true)
    try await wait()
    expect(store.project.features.count == 2 && near(store.bodies.last!.volume, 12000), "one undo")

    // The editor shows where the path is measured from and where the wall grows.
    var shown: [ViewportMark] = []
    let editor = EditFields(feature: rib, sketch: nil, isNew: true, bodies: store.bodies, variables: nil, canPreview: true, canApply: true,
                            reach: store.reach, soloStep: .constant(nil), preview: { _ in }, invalidatePreview: {}, findSides: store.sides,
                            mark: { shown = $0 }, paths: [(line.id, "Trayectoria")]) { _ in }
    let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: editor)
    window.orderBack(nil)
    for _ in 0..<300 where shown.count != 4 { try await Task.sleep(for: .milliseconds(10)) }
    window.close()
    expect(shown.map(\.text) == ["Origen", "U", "V", "Crece"] && shown[1].at.x > shown[0].at.x && shown[3].at.z > shown[0].at.z, "marks \(shown)")

    // Proposals of the assistant and MCP, path and rib together.
    func proposal(_ height: Double, _ side: String) throws -> Project {
        let json = #"[{"type":"create_path","resultRef":"t","name":"Trazado","plane":"XY","pointsMm":[[-20,0],[20,0]],"arcsDegrees":[0]},{"type":"rib","target":"\#(box.id.uuidString)","tool":"t","resultRef":"n","name":"Refuerzo","faceNumber":\#(top),"thicknessMm":3,"side":"\#(side)","reversed":false,"heightMm":\#(height)}]"#
        return try Project(features: [box]).applying(JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8)))
    }
    for side in ["left", "center", "right"] {
        let made = try open(try proposal(10, side)).bodies.last!.volume
        expect(near(made, 13200), "proposal \(side) \(made)")
    }
    let refused: Bool
    do { refused = try !open(try proposal(0, "center")).stops.isEmpty } catch { refused = true }
    expect(refused, "no stop was accepted")
    let asked = try open(try proposal(10, "center")).project
    let change = #"[{"type":"set_parameter","featureId":"\#(asked.features.last!.id.uuidString)","parameter":"height","valueMm":20}]"#
    let changed = try open(try asked.applying(JSONDecoder().decode([AgentOperation].self, from: Data(change.utf8)))).bodies.last!.volume
    expect(near(changed, 14400), "set_parameter \(changed)")
    print("Rib: volumes, references, path changes, formulas, copies, undo, STEP, editor and proposals passed.")
}
