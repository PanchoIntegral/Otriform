import Foundation
import OtriformEngine
import simd

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: String = "", line: UInt = #line) throws {
    let passed = try condition()
    if !passed { FileHandle.standardError.write(Data("Path3DDocumentChecks.swift:\(line) \(what)\n".utf8)) }
    precondition(passed, what, line: line)
}

private func rejected(_ part: String, line: UInt = #line, _ action: () throws -> Any) throws {
    do { _ = try action(); try expect(false, "Aceptado: \(part)", line: line) }
    catch { try expect(error.localizedDescription.contains(part), "\(part) / \(error.localizedDescription)", line: line) }
}

private func straight(_ positions: [SIMD3<Double>]) throws -> Path3D {
    try Path3D(points: positions.map { Path3DPoint(position: $0) })
}

private func path(_ project: Project) -> Path3D {
    guard case .path3D(let path) = project.features[0].operation else { fatalError() }
    return path
}

/// The face at the side of the sweep that begins at each point, by name.
private func faceNames(_ project: Project, of step: UUID) throws -> Set<FaceName> {
    let pin = try Kernel.pinning(project)
    var names: Set<FaceName> = [], number: UInt32 = 1
    while let pinned = try? pin(.detail(step, Detail(kind: .shell, face: number, edge: 0), 1)),
          let reference = pinned.selection?.faceReference {
        names.formUnion(reference.names)
        number += 1
    }
    return names
}

/// Acceptance of phase 28, delivery 5, on the document (task 28.24).
@MainActor
func checkPath3DDocuments() async throws {
    // A straight run of 100 mm.
    let line = Feature(operation: .path3D(try straight([[0, 0, 0], [0, 0, 100]])))
    let rod = Feature(operation: .sweep(line.id, 5))
    var result = try Kernel.regenerate(Project(features: [line, rod]))
    try expect(result.stops.isEmpty && result.bodies.count == 1 && result.bodies[0].isClosedMesh())
    try expect(abs(result.bodies[0].volume - 7853.9816) < 0.001, "\(result.bodies[0].volume)")

    // A spline that leaves every plane, saved and read again.
    var space = try straight([[0, 0, 0], [60, 0, 0], [60, 40, 30]])
    try space.insertControl([20, 10, 8], side: 0, at: 0)
    try space.insertControl([40, -6, 14], side: 0, at: 1)
    // Smooth into the straight side: the engine cannot mitre every corner next to a curve.
    try space.setTangent(1, true)
    let course = Feature(operation: .path3D(space)), tube = Feature(operation: .sweep(course.id, 2))
    result = try Kernel.regenerate(Project(features: [course, tube]))
    try expect(result.stops.isEmpty && result.bodies[0].isClosedMesh())
    var project = result.project
    let names = try faceNames(project, of: tube.id)
    try expect(names.count == 4, "\(names.map(\.key))")
    let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
    try expect(saved.schemaVersion == Project.currentVersion && path(saved) == path(project))
    let again = try Kernel.regenerate(saved)
    try expect(abs(again.bodies[0].volume - result.bodies[0].volume) < 1e-6 && faceNames(again.project, of: tube.id) == names)
    // With splines it is marked: no hollowing.
    let open = Feature(operation: .detail(tube.id, Detail(kind: .shell, face: 1, edge: 0), 0.5))
    try rejected("splines") { try Kernel.regenerate(Project(features: [course, tube, open]), from: project) }

    // Moving an interior point makes the sweep again and keeps the names of its faces.
    var moved = path(project)
    try moved.movePoint(1, to: [70, 0, 5])
    var next = project
    next.features[0].operation = .path3D(moved)
    try expect(next.affected(since: project) == [course.id, tube.id])
    let before = result.bodies[0].volume
    result = try Kernel.queue.sync { try Kernel.regenerate(next, from: project) }
    try expect(result.stops.isEmpty && abs(result.bodies[0].volume - before) > 1)
    try expect(try faceNames(result.project, of: tube.id) == names)
    project = result.project

    // A point more in the straight side: the spline side keeps its name.
    var split = path(project)
    try split.insertPoint((split.points[1].position + split.points[2].position) / 2 + [4, 0, 0], at: 2)
    var wider = project
    wider.features[0].operation = .path3D(split)
    let more = try faceNames(Kernel.regenerate(wider).project, of: tube.id)
    try expect(more.count == 5 && names.isSubset(of: more), "\(more.map(\.key))")

    // Refused: a side without length, and a radius with which the tube runs into itself.
    try rejected("longitud cero") { try straight([[0, 0, 0], [0, 0, 0], [0, 0, 10]]) }
    try rejected("se cruza") { try Kernel.regenerate(Project(features: [
        Feature(id: line.id, operation: .path3D(try straight([[0, 0, 0], [40, 0, 0], [40, 6, 0], [0, 6, 0]]))), rod])) }

    // A proposal may sweep the path, but not write over it.
    func apply(_ fields: [String: Any]) throws -> Project {
        try project.applying([JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: fields))])
    }
    try expect(path(apply(["type": "rename", "featureId": course.id.uuidString, "name": "Tubo"])) == path(project))
    try rejected("trayectoria 3D") {
        try apply(["type": "create_sketch", "resultRef": course.id.uuidString, "plane": "XY", "profile": "circle", "xMm": 0, "yMm": 0, "radiusMm": 5])
    }

    // In the window: open, edit a point, undo, suppress.
    let file = URL.temporaryDirectory.appending(path: "otriform-path3d-\(UUID()).otriform")
    try JSONEncoder().encode(project).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = Workspace()
    func settle() async throws {
        while store.busy { try await Task.sleep(for: .milliseconds(1)) }
        try expect(store.issue == nil, store.issue ?? "")
    }
    store.open(from: file)
    try await settle()
    let volume = store.bodies[0].volume
    var step = store.project.features[0]
    var edited = path(store.project)
    try edited.movePoint(2, to: [60, 40, 60])
    step.operation = .path3D(edited)
    store.apply(step)
    try await settle()
    try expect(path(store.project) == edited && store.bodies[0].volume > volume + 1)
    store.moveHistory(back: true)
    try await settle()
    try expect(path(store.project) == path(project) && abs(store.bodies[0].volume - volume) < 1e-6)
    store.toggleSuppression(course.id) { _ in true }
    try await settle()
    try expect(store.bodies.isEmpty)
    store.toggleSuppression(course.id) { _ in true }
    try await settle()
    try expect(abs(store.bodies[0].volume - volume) < 1e-6)
}
