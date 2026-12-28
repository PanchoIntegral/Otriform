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
        window.orderBack(nil)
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

    /// Stops these steps as if their face or edge were gone.
    func stop(_ stops: [UUID: StepStop]) async throws {
        store.simulate(stops, bodies: try Kernel.bodies(Project(features: store.project.features.filter { stops[$0.id] == nil })))
        try await wait("No warning") { shows(StepStop.count(stops.count)) }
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

/// The whole window with simulated stops, used through its accessibility elements.
@MainActor
func checkStepStops() async throws {
    try checkRepairs()

    let batch = Batch(title: "Placa")
    let box = Feature(operation: .box(60, 40, 10), batch: batch), nut = Feature(operation: .box(5, 5, 5), name: "Tuerca")
    let round = Feature(operation: .detail(box.id, Detail(kind: .fillet, face: 0, edge: 1), 2), batch: batch)
    let hole = Feature(operation: .hole(round.id, .xy, 30, 20, 8), batch: batch)
    let stage = Stage(), store = stage.store
    defer { stage.window.close(); Stage.readAloud(false) }
    try await stage.apply([box, round, hole, nut])
    precondition(!stage.shows("detenido") && !stage.offers("Eliminar paso…"))
    let stops = [round.id: StepStop(cause: .lost, message: "Desapareció la arista elegida."),
                 hole.id: StepStop(cause: .dependency(round.id), message: "Necesita el cuerpo de «Redondeo».")]
    try await stage.stop(stops)

    // The warning opens the history and its group at the first stopped step, the closed group says it, and the dependent leads there too.
    try await stage.press("Ver el paso detenido «Redondeo»")
    let group = "Placa, 3 pasos, 2 pasos detenidos"
    try await stage.press(group)
    try await stage.wait("The group stays open") { stage.shows(group + "|Plegado") && !stage.shows("Redondeo. Detenido") }
    try await stage.press("Ver el paso detenido «Redondeo»")
    try await stage.wait("Not selected") { store.selected == round.id && stage.shows("Redondeo. Detenido. Desapareció") }
    try await stage.wait("Not explained") { stage.shows("Perforación. Espera a «Redondeo». Necesita") }
    store.selected = hole.id
    try await stage.press("Ir a «Redondeo»")
    try await stage.wait("The cause is not selected") { store.selected == round.id && stage.offers("Elegir otra arista") }
    precondition(!stage.offers("Aplicar") && !stage.offers("Previsualizar"))

    // Choosing: only an edge of the body it works on, and nothing in the viewport loses the repair.
    let saved = store.project.features.map(\.operation), revision = store.revision
    try await stage.press("Elegir otra arista")
    try await stage.wait("No instructions") { stage.shows("clic en una arista de «Caja · 1»") }
    stage.viewport.pick?(nut.id, nil, 2, false)
    stage.viewport.pick?(box.id, 3, nil, false)
    stage.viewport.pick?(nil, nil, nil, false)
    stage.viewport.onPress?(box.id, 0, 5)
    stage.viewport.onContext?(box.id, 0, .shell)
    try await Task.sleep(for: .milliseconds(50))
    precondition(!store.busy && store.featurePreview == nil && store.selected == round.id && stage.shows("clic en una arista") && !stage.offers("Aplicar"))
    stage.viewport.pick?(box.id, nil, 5, false)
    try await stage.wait("No preview") { store.featurePreview != nil && !store.busy }
    precondition(store.featurePreview!.contains { $0.id == hole.id } && store.revision == revision)
    stage.viewport.pick?(box.id, nil, 6, false) // the numbers of a preview are not those of the body
    try await stage.wait("The repair was lost") { stage.offers("Aplicar") }

    // Escape leaves everything as it was.
    precondition(stage.escape())
    try await stage.wait("Still repairing") { store.featurePreview == nil && !stage.offers("Cancelar") }
    precondition(store.stops == stops && store.selected == round.id && store.revision == revision)
    precondition(store.project.features.map(\.operation) == saved)

    // Hiding the preview keeps the choice, and applying changes the edge and nothing else.
    try await stage.press("Elegir otra arista")
    try await stage.wait("No instructions") { stage.shows("clic en una arista") }
    stage.viewport.pick?(box.id, nil, 5, false)
    try await stage.wait("No preview") { store.featurePreview != nil && !store.busy }
    try await stage.press("Ocultar")
    try await stage.wait("The choice is not shown") { store.featurePreview == nil && stage.viewport.edge == 5 && stage.viewport.selected == [box.id] }
    try await stage.press("Aplicar")
    try await stage.wait("Not repaired") { store.revision == revision + 1 && !store.busy }
    guard case .detail(box.id, let detail, 2) = store.project.features[1].operation else { fatalError("Another step changed") }
    precondition(detail.edge == 5 && detail.edgeReference != nil && detail.faceReference == nil && store.stops.isEmpty)
    try await stage.wait("The warning stays") { !stage.shows("detenido") }
    store.moveHistory(back: true)
    try await stage.wait("Not undone") { !store.busy }
    precondition(store.project.features.map(\.operation) == saved)

    // Removing is a proposal: it can be cancelled, applied and undone.
    try await stage.stop(stops)
    store.selected = round.id
    for approve in [false, true] {
        try await stage.press("Eliminar paso…")
        try await stage.wait("No proposal") { store.chatPlan != nil && stage.shows("Eliminar «Redondeo»") }
        precondition(store.project.features.count == 4)
        store.resolveChat(store.chatPlan!.id, approve: approve)
        try await stage.wait("Not resolved") { store.chatPlan == nil && !store.busy }
    }
    precondition(store.project.features.map(\.id) == [box.id, hole.id, nut.id] && store.project.features[1].operation.inputs == [box.id])

    // A sketch moves to another face as it is, and its cut comes back with it.
    var profile = PolygonSketch(support: SketchSupport(body: nut.id, face: 1))
    profile.vertices = [[-1, -1], [1, -1], [1, 1], [-1, 1]].map { SketchVertex(position: $0) }
    let sketch = Feature(operation: .polygon(profile)), cut = Feature(operation: .relief(sketch.id, 2, true))
    try await stage.apply([sketch, cut])
    try await stage.stop([sketch.id: StepStop(cause: .ambiguous, message: "Hay dos caras posibles."),
                          cut.id: StepStop(cause: .dependency(sketch.id), message: "Necesita «Boceto en cara».")])
    store.selected = sketch.id
    try await stage.press("Elegir otra cara")
    try await stage.wait("No menu") { stage.shows("Sin elegir") }
    stage.viewport.pick?(nut.id, 3, nil, false)
    try await stage.wait("No preview") { store.featurePreview?.contains { $0.id == cut.id && abs($0.volume - 117) < 1e-3 } == true && !store.busy }
    try await stage.press("Aplicar")
    try await stage.wait("Not repaired") { store.stops.isEmpty && !store.busy }
    precondition(store.project.features.first { $0.id == sketch.id }!.operation.selection?.face == 4 && store.bodies.contains { $0.id == cut.id })
    print("Stopped steps: history, warning, repair, escape, undo and removal passed.")
}
