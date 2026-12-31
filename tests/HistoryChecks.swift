import Foundation

@MainActor
func checkHistoryEditing() async throws {
    let store = Workspace()
    let sketch = Feature(operation: .sketch(.xy, false, 0, 0, 60, 40))
    let extrusion = Feature(operation: .extrude(sketch.id, 10))
    let hole = Feature(operation: .hole(extrusion.id, .xy, 30, 20, 8))
    let box = Feature(operation: .box(5, 5, 5))
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    func settle() async throws {
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.issue == nil, store.issue ?? "")
        precondition(store.stops.isEmpty)
        precondition(store.bodies.first { $0.id == box.id }?.volume.rounded() == 125)
    }
    func plate(_ drilled: Bool) {
        let id = drilled ? hole.id : extrusion.id
        let volume = store.bodies.first { $0.id == id }!.volume
        precondition(store.bodies.count == 2 && abs(volume - (drilled ? 23497.35 : 24000)) < 0.03)
    }
    func toggle(_ step: Feature, dependents: [UUID] = []) async throws {
        var confirmed = false
        store.toggleSuppression(step.id) { steps in
            precondition(steps.map(\.id) == dependents)
            confirmed = true
            return true
        }
        precondition(confirmed == !dependents.isEmpty)
        try await settle()
    }
    let original = Project(schemaVersion: 8, features: [sketch, extrusion, hole, box])
    try JSONEncoder().encode(original).write(to: file)
    store.open(from: file)
    try await settle()
    plate(true)
    try await toggle(hole)
    plate(false)
    store.moveHistory(back: true)
    try await settle()
    plate(true)
    store.moveHistory(back: false)
    try await settle()
    plate(false)
    try await toggle(hole)
    plate(true)
    try await toggle(sketch, dependents: [extrusion.id, hole.id])
    let inactive = store.project
    var invalid = inactive
    invalid.features.append(Feature(operation: .extrude(sketch.id, 5)))
    do {
        _ = try Kernel.regenerate(invalid, from: inactive)
        preconditionFailure("Accepted a new extrusion on an inactive sketch")
    } catch CADFailure.message(let message) { precondition(message.contains("Reactiva")) }
    try await toggle(sketch)
    plate(true)
    let revision = store.revision
    store.toggleSuppression(extrusion.id) { steps in
        precondition(steps.map(\.id) == [hole.id])
        return false
    }
    precondition(!store.busy && store.revision == revision && store.suppressedBy.isEmpty)
    try await toggle(extrusion, dependents: [hole.id])
    precondition(store.bodies.count == 1 && store.suppressedBy[hole.id] == extrusion.id)
    try await toggle(extrusion)
    plate(true)
    try await toggle(hole)
    try await toggle(extrusion)
    try await toggle(extrusion)
    plate(false)
    precondition(store.suppressedBy[hole.id] == hole.id)
    for _ in 0..<3 {
        store.moveStep(box.id, up: true)
        try await settle()
    }
    let order = [box.id, sketch.id, extrusion.id, hole.id]
    precondition(store.project.features.map(\.id) == order)
    store.moveHistory(back: true)
    try await settle()
    precondition(store.project.features.first?.id == sketch.id)
    store.moveHistory(back: false)
    try await settle()
    let before = store.revision
    store.moveStep(hole.id, up: true)
    while store.busy { try await Task.sleep(for: .milliseconds(10)) }
    precondition(store.issue?.contains(extrusion.title) == true && store.revision == before)
    store.issue = nil
    store.save(to: file)
    try await settle()
    store.open(from: file)
    try await settle()
    precondition(store.project.schemaVersion == Project.currentVersion && store.project.features.map(\.id) == order)
    plate(false)
    try await toggle(hole)
    plate(true)
    precondition(store.project.features.last?.operation == hole.operation)
    print("History: suppression, dependencies, cancellation, order, undo, redo and v8 migration passed.")
}
