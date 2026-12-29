import AppKit
import SwiftUI

/// Every accessibility element, as VoiceOver goes through them. SwiftUI's only answer to dynamic calls.
@MainActor
private func elements(_ root: AnyObject, _ depth: Int = 0) -> [AnyObject] {
    guard depth < 60 else { return [] }
    // The rows of a list hide what they contain until they are asked in another way.
    let children = (root as? NSTableView)?.subviews ?? root.accessibilityChildren?() ?? []
    return [root] + children.flatMap { elements($0 as AnyObject, depth + 1) }
}

/// One of its texts, which SwiftUI also gives with attributes.
private func spoken(_ element: AnyObject) -> (String) -> String? {
    { name in
        guard element.responds(to: Selector(name)), let value = element.perform(Selector(name))?.takeUnretainedValue() else { return nil }
        let text = value as? String ?? (value as? NSAttributedString)?.string ?? ""
        return text.isEmpty ? nil : text
    }
}

@MainActor
private final class Stage {
    let store = Workspace()
    let window: NSWindow
    let host: NSHostingView<WorkspaceView>

    init() {
        host = NSHostingView(rootView: WorkspaceView(store: store))
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBehindDesktop()
        Self.readAloud(true)
    }

    /// SwiftUI only makes the elements when something like VoiceOver asks for them.
    static func readAloud(_ on: Bool) {
        NSApplication.shared.accessibilitySetValue(on, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
    }

    func wait(_ what: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        precondition(condition(), "\(what) · \(store.issue ?? "") · \(texts)", line: line)
    }

    var texts: [String] {
        elements(host).map { ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap(spoken($0)).joined(separator: "|") }
            .filter { !$0.isEmpty }
    }
    func shows(_ text: String) -> Bool { texts.contains { $0.contains(text) } }

    private func button(_ name: String) -> AnyObject? {
        elements(host).first {
            $0.accessibilityRole?() == .button && $0.isAccessibilityEnabled?() == true && ["accessibilityLabel", "accessibilityTitle"].compactMap(spoken($0)).contains(name)
        }
    }
    func offers(_ name: String) -> Bool { button(name) != nil }
    func press(_ name: String, line: UInt = #line) async throws {
        try await wait("No button «\(name)»", line: line) { offers(name) }
        precondition(button(name)?.accessibilityPerformPress?() == true, "«\(name)» did nothing", line: line)
    }

    var viewport: MetalViewport {
        func find(_ view: NSView) -> MetalViewport? { view as? MetalViewport ?? view.subviews.lazy.compactMap(find).first }
        return find(host)!
    }

    func escape() -> Bool {
        window.performKeyEquivalent(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
    }

    func apply(_ features: [Feature]) async throws {
        for feature in features {
            store.apply(feature)
            try await wait("Not applied") { !store.busy }
            precondition(store.issue == nil, store.issue ?? "")
        }
    }
}

private func checkRepairs() throws {
    let box = Feature(operation: .box(60, 40, 10)), other = UUID()
    let pinned = FaceReference(names: [], parts: 1, neighbors: [])
    let press = Feature(operation: .press(box.id, 2, 5, pinned))
    precondition(press.repaired(body: box.id, face: 4, edge: nil)?.operation == .press(box.id, 4, 5))
    for next in [press.repaired(body: other, face: 4, edge: nil), press.repaired(body: box.id, face: nil, edge: 4),
                 press.repaired(body: box.id, face: 0, edge: nil), press.repaired(body: nil, face: 4, edge: nil)] { precondition(next == nil) }
    let edge = EdgeReference(sides: [], parts: 1, ends: [])
    let round = Feature(operation: .detail(box.id, Detail(kind: .fillet, face: 0, edge: 3, edgeReference: edge), 2))
    precondition(round.repaired(body: box.id, face: nil, edge: 7)?.operation == .detail(box.id, Detail(kind: .fillet, face: 0, edge: 7), 2))
    precondition(round.repaired(body: box.id, face: 7, edge: nil) == nil)
    var profile = PolygonSketch(support: SketchSupport(body: box.id, face: 1, reference: pinned))
    profile.vertices = [[0, 0], [5, 0], [5, 5]].map { SketchVertex(position: $0) }
    let sketch = Feature(operation: .polygon(profile))
    guard case .polygon(let moved)? = sketch.repaired(body: box.id, face: 6, edge: nil)?.operation else { fatalError("The sketch was lost") }
    precondition(moved.support == SketchSupport(body: box.id, face: 6) && moved.vertices == profile.vertices)
    precondition(box.repaired(body: box.id, face: 1, edge: nil) == nil)

    // Later steps go on from the body, so the sketch cannot stay without its cut.
    let cut = Feature(operation: .relief(sketch.id, 2, true)), hole = Feature(operation: .hole(cut.id, .xy, 30, 20, 4))
    func removed(_ feature: Feature, _ features: [Feature]) -> [UUID] { Project(features: features).removal(of: feature).map(\.id) }
    precondition(removed(sketch, [box, sketch, cut, hole]) == [sketch.id, cut.id] && removed(cut, [box, sketch, cut, hole]) == [sketch.id, cut.id])
    precondition(removed(cut, [box, sketch, cut]) == [cut.id] && removed(hole, [box, sketch, cut, hole]) == [hole.id])
}

/// Number of the vertical edge at this corner.
private func upright(_ x: Float, _ y: Float, of body: Body) -> UInt32 {
    Dictionary(grouping: body.outlines, by: \.face).first { $0.value.allSatisfy { abs($0.x - x) < 0.01 && abs($0.y - y) < 0.01 } }!.key
}

/// The window, used through its accessibility elements on two reference documents.
@MainActor
func checkStepStops() async throws {
    try checkRepairs()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reparar-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder); Stage.readAloud(false) }
    try await checkEdgeRepair(in: folder)
    try await checkSketchRepair()
    print("Stopped steps in the window: history, warning, repair, escape, saving, undo and removal passed.")
}

private func reference(_ name: String) throws -> Project {
    try JSONDecoder().decode(Project.self, from: Data(contentsOf: URL(fileURLWithPath: "tests/referencias/\(name).otriform")))
}

@MainActor
private func checkEdgeRepair(in folder: URL) async throws {
    // In one group, with a step after the fillet and another body.
    var project = try reference("bolsillo-redondeo")
    let batch = Batch(title: "Soporte"), round = project.features[4], cut = project.features[3], place = project.features[2]
    precondition(round.title == "Esquina" && cut.title == "Bolsillo" && place.title == "Posición")
    let hole = Feature(operation: .hole(round.id, .xy, 8, 8, 4), name: "Taladro"), nut = Feature(operation: .box(5, 5, 5), name: "Tuerca")
    project.features.append(hole)
    for i in project.features.indices { project.features[i].batch = batch }
    project.features.append(nut)
    let file = folder.appendingPathComponent("a.otriform")
    try JSONEncoder().encode(project).write(to: file)

    let stage = Stage(), store = stage.store
    defer { stage.window.close() }
    store.open(from: file)
    try await stage.wait("Not opened") { !store.busy && store.bodies.count == 2 }
    precondition(!stage.shows("detenido") && !stage.offers("Eliminar paso"))

    // The pocket takes the rounded corner away.
    guard case .transform(let tool, _) = place.operation else { fatalError("Not a placement") }
    try await stage.apply([Feature(id: place.id, operation: .transform(tool, Placement(x: 50, y: 35, z: -5)), name: place.name, batch: batch)])
    let stops = store.stops
    precondition(stops.count == 2 && stops[round.id]?.cause == .lost && stops[hole.id]?.cause == .dependency(round.id))

    // The warning opens the history and its group at the first stopped step, the closed group says it, and the dependent leads there too.
    try await stage.press("Ver el paso detenido «Esquina»")
    let group = "Soporte, 6 pasos, 2 pasos detenidos"
    try await stage.press(group)
    try await stage.wait("The group stays open") { stage.shows(group + "|Plegado") && !stage.shows("Esquina. Detenido") }
    try await stage.press("Ver el paso detenido «Esquina»")
    try await stage.wait("Not selected") { store.selected == round.id && stage.shows("Esquina. Detenido. Ya no existe la arista elegida.") }
    try await stage.wait("Not explained") { stage.shows("Taladro. Espera a «Esquina». Necesita «Esquina»") }
    store.selected = hole.id
    try await stage.press("Ir a «Esquina»")
    try await stage.wait("The cause is not selected") { store.selected == round.id && stage.offers("Elegir otra arista") }
    precondition(!stage.offers("Aplicar") && !stage.offers("Previsualizar"))

    // Choosing: only an edge of the body it works on, seen even if hidden, and nothing in the viewport loses the repair.
    let saved = store.project.features.map(\.operation), revision = store.revision
    let edge = upright(0, 40, of: store.bodies.first { $0.id == cut.id }!)
    store.setHidden([cut.id], true)
    try await stage.press("Elegir otra arista")
    try await stage.wait("No instructions") { stage.shows("clic en una arista de «Bolsillo»") && stage.viewport.hiddenBodies.isEmpty }
    stage.viewport.pick?(nut.id, nil, 2, false)
    stage.viewport.pick?(cut.id, 3, nil, false)
    stage.viewport.pick?(nil, nil, nil, false)
    stage.viewport.onPress?(cut.id, 0, 5)
    stage.viewport.onContext?(cut.id, 0, .shell)
    try await Task.sleep(for: .milliseconds(50))
    precondition(!store.busy && store.featurePreview == nil && store.selected == round.id && stage.shows("clic en una arista") && !stage.offers("Aplicar"))
    stage.viewport.pick?(cut.id, nil, edge, false)
    try await stage.wait("No preview") { store.featurePreview != nil && !store.busy }
    precondition(Set(store.featurePreview!.map(\.id)) == [hole.id, nut.id] && store.revision == revision)
    stage.viewport.pick?(cut.id, nil, edge, false) // the numbers of a preview are not those of the body
    try await stage.wait("The repair was lost") { stage.offers("Aplicar") }

    // Choosing again starts over, and escape leaves everything as it was.
    try await stage.press("Elegir otra arista")
    try await stage.wait("The choice stays") { store.featurePreview == nil && stage.shows("clic en una arista") && !stage.offers("Aplicar") }
    stage.viewport.pick?(cut.id, nil, edge, false)
    try await stage.wait("No preview") { store.featurePreview != nil && !store.busy }
    precondition(stage.escape())
    try await stage.wait("Still repairing") { store.featurePreview == nil && !stage.offers("Cancelar") }
    precondition(store.stops == stops && store.selected == round.id && store.revision == revision && store.issue == nil)
    precondition(store.project.features.map(\.operation) == saved)

    // Hiding the preview keeps the choice, and applying changes the edge and nothing else.
    try await stage.press("Elegir otra arista")
    try await stage.wait("No instructions") { stage.shows("clic en una arista") }
    stage.viewport.pick?(cut.id, nil, edge, false)
    try await stage.wait("No preview") { store.featurePreview != nil && !store.busy }
    try await stage.press("Ocultar")
    try await stage.wait("The choice is not shown") { store.featurePreview == nil && stage.viewport.edge == edge && stage.viewport.selected == [cut.id] }
    try await stage.press("Aplicar")
    try await stage.wait("Not repaired") { store.revision == revision + 1 && !store.busy }
    guard case .detail(cut.id, let detail, 2) = store.project.features[4].operation else { fatalError("Another step changed") }
    precondition(detail.edge == edge && detail.edgeReference != nil && detail.faceReference == nil && store.stops.isEmpty)
    try await stage.wait("The warning stays") { !stage.shows("detenido") }

    // Saved, opened again and undone.
    let repaired = store.project.features.map(\.operation), volumes = store.bodies.map(\.volume)
    store.save(to: file)
    try await stage.wait("Not saved") { !store.busy && !store.dirty }
    let reopened = Workspace()
    reopened.open(from: file)
    try await stage.wait("Not opened again") { !reopened.busy && reopened.bodies.count == 2 }
    precondition(reopened.stops.isEmpty && reopened.project.features.map(\.operation) == repaired && zip(reopened.bodies, volumes).allSatisfy { abs($0.volume - $1) < 1e-6 })
    store.moveHistory(back: true)
    try await stage.wait("Not undone") { !store.busy }
    precondition(store.project.features.map(\.operation) == saved && store.stops == stops)

    store.selected = round.id
    try await stage.press("Eliminar paso")
    try await stage.wait("Not removed") { store.stops.isEmpty && !store.busy }
    precondition(!store.project.features.contains { $0.id == round.id } && store.project.features.first { $0.id == hole.id }!.operation.inputs == [cut.id])
    store.moveHistory(back: true)
    try await stage.wait("The removal was not undone") { store.stops == stops && !store.busy }
}

@MainActor
private func checkSketchRepair() async throws {
    let project = try reference("muesca-boceto"), sketch = project.features[4], relief = project.features[5], place = project.features[2]
    let stage = Stage(), store = stage.store
    defer { stage.window.close() }
    store.open(from: URL(fileURLWithPath: "tests/referencias/muesca-boceto.otriform"))
    try await stage.wait("Not opened") { !store.busy && store.bodies.count == 1 }
    // The step after the cut goes on from the body once both are gone.
    let hole = Feature(operation: .hole(relief.id, .xy, 8, 20, 4), name: "Taladro")
    guard case .transform(let tool, _) = place.operation else { fatalError("Not a placement") }
    try await stage.apply([hole, Feature(id: place.id, operation: .transform(tool, Placement(x: 20, y: -5, z: 5)), name: place.name)])
    let stops = store.stops, body = store.bodies[0]
    precondition(stops.count == 3 && stops[sketch.id]?.origin == nil && stops[relief.id]?.cause == .dependency(sketch.id))
    let face = Dictionary(grouping: body.vertices, by: \.face).first { $0.value.allSatisfy { $0.z < 0.01 } }!.key

    store.selected = sketch.id
    try await stage.press("Elegir otra cara")
    try await stage.wait("No menu") { stage.shows("Sin elegir") }
    stage.viewport.pick?(body.id, face, nil, false)
    try await stage.wait("No preview") { store.featurePreview?.map(\.id) == [hole.id] && !store.busy }
    precondition(store.stops == stops)
    try await stage.press("Aplicar")
    try await stage.wait("Not repaired") { store.stops.isEmpty && !store.busy }
    precondition(store.issue == nil && store.project.features[4].operation.selection?.face == face + 1 && store.bodies.map(\.id) == [hole.id])
    store.moveHistory(back: true)
    try await stage.wait("Not undone") { store.stops == stops && !store.busy }

    // The sketch and its cut only go together, shown first.
    store.selected = relief.id
    for approve in [false, true] {
        try await stage.press("Eliminar paso")
        try await stage.wait("No proposal") { store.chatPlan != nil && stage.shows("Eliminar «Boceto de Marca» y «Marca»") }
        precondition(store.project.features.count == 7)
        store.resolveChat(store.chatPlan!.id, approve: approve)
        try await stage.wait("Not resolved") { store.chatPlan == nil && !store.busy }
    }
    precondition(store.stops.isEmpty && store.project.features.count == 5 && store.bodies.map(\.id) == [hole.id])
}
