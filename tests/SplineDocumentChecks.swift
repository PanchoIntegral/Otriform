import Foundation
import OtriformEngine
import simd

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: String = "", line: UInt = #line) throws {
    let passed = try condition()
    if !passed { FileHandle.standardError.write(Data("SplineDocumentChecks.swift:\(line) \(what)\n".utf8)) }
    precondition(passed, what, line: line)
}

private func rejected(_ part: String, line: UInt = #line, _ action: () throws -> Any) throws {
    do { _ = try action(); try expect(false, "Aceptado: \(part)", line: line) }
    catch { try expect(error.localizedDescription.contains(part), "\(part) / \(error.localizedDescription)", line: line) }
}

private func profile(_ project: Project, _ i: Int = 0) -> PolygonSketch {
    guard case .polygon(let sketch) = project.features[i].operation else { fatalError() }
    return sketch
}

/// Area of the main contour as the model draws it, to compare with what the engine builds.
private func area(_ sketch: PolygonSketch) -> Double {
    let points = sketch.vertices.indices.flatMap { sketch.samples(side: $0, count: 4000).dropLast() }
    return abs(points.indices.reduce(0) { sum, i in
        let a = points[i], b = points[(i+1) % points.count]
        return sum + (a.x*b.y - a.y*b.x) / 2
    })
}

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

/// Acceptance of phase 28, delivery 4, on the document (task 28.19).
func checkSplineDocuments() throws {
    var square = PolygonSketch(vertices: [[0, 0], [40, 0], [40, 20], [0, 20]].map { SketchVertex(position: $0) })
    let straight = Feature(operation: .polygon(square)), block = Feature(operation: .extrude(straight.id, 5))
    let plainNames = try faceNames(Project(features: [straight, block]), of: block.id)

    try square.makeSpline(0, points: [[12, -6], [28, -3]])
    square.constraints = [SketchConstraint(kind: .smooth, refs: [square.vertices[0].id!, square.vertices[1].id!])]
    try square.solveRelations()
    var sketch = straight
    sketch.operation = .polygon(square)
    var project = Project(features: [sketch, block])
    var result = try Kernel.regenerate(project)
    try expect(result.stops.isEmpty && result.bodies[0].isClosedMesh())
    try expect(abs(result.bodies[0].volume - area(square) * 5) < 0.01, "\(result.bodies[0].volume) \(area(square) * 5)")
    // Sides keep the names they had while straight: they go by the vertex.
    let names = try faceNames(result.project, of: block.id)
    try expect(names == plainNames && names.count == 6, "\(names.map(\.key)) \(plainNames.map(\.key))")
    project = result.project

    let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
    try expect(saved.schemaVersion == Project.currentVersion && profile(saved) == profile(project) && profile(saved).constraints == square.constraints)
    let joint = (profile(saved).evaluate(side: 0, at: 1), profile(saved).evaluate(side: 1, at: 0))
    try expect(length(joint.0.position - joint.1.position) < 1e-9 && length(joint.0.tangent - joint.1.tangent) < 1e-6)

    // A spline point changes: what depends on the sketch is made again.
    var edited = profile(project)
    try edited.moveSplinePoint(0, 0, to: [12, -10])
    var next = project
    next.features[0].operation = .polygon(edited)
    try expect(next.affected(since: project) == [sketch.id, block.id])
    let before = result.bodies[0].volume
    result = try Kernel.queue.sync { try Kernel.regenerate(next, from: project) }
    try expect(result.stops.isEmpty && result.bodies[0].volume > before + 1)
    try expect(abs(result.bodies[0].volume - area(profile(result.project)) * 5) < 0.01)
    try expect(try faceNames(result.project, of: block.id) == names)
    project = result.project

    // A contour of one vertex, closed by its own spline.
    var loop = PolygonSketch()
    try loop.addSpline([[0, 0], [10, 0], [12, 8], [2, 9]], closed: true)
    let round = Feature(operation: .polygon(loop))
    let disc = try Kernel.regenerate(Project(features: [round, Feature(operation: .extrude(round.id, 3))]))
    try expect(disc.stops.isEmpty && abs(disc.bodies[0].volume - area(loop) * 3) < 0.01)

    // Refused on opening, also in a suppressed step.
    var broken = project
    var bad = profile(project)
    bad.vertices[0].spline!.points = [bad.vertices[0].position]
    broken.features[0].operation = .polygon(bad)
    broken.features[0].suppressed = true
    try rejected("coincidentes") { try Kernel.regenerate(broken) }

    // A transition does not take splines.
    let other = Feature(operation: .polygon(PolygonSketch(vertices: [[0, 0], [10, 0], [0, 10]].map { SketchVertex(position: $0) })))
    try rejected("no admite splines") {
        try Kernel.regenerate(Project(features: [sketch, other, Feature(operation: .loft(sketch.id, other.id, 10))]))
    }
    try rejected("trayectoria abierta") {
        try Kernel.regenerate(Project(features: [sketch, Feature(operation: .sweep(sketch.id, 1))]))
    }

    // A path with a spline goes through the curve sweep.
    var path = PolygonSketch(openPath: true, vertices: [[0, 0], [60, 0]].map { SketchVertex(position: $0) })
    try path.makeSpline(0, points: [[20, 8], [40, -8]])
    let course = Feature(operation: .polygon(path)), tube = Feature(operation: .sweep(course.id, 2))
    let swept = try Kernel.regenerate(Project(features: [course, tube]))
    let long = path.samples(side: 0, count: 4000)
    let reach = zip(long, long.dropFirst()).reduce(0) { $0 + length($1.1 - $1.0) }
    try expect(swept.stops.isEmpty && abs(swept.bodies[0].volume - .pi * 4 * reach) < 1, "\(swept.bodies[0].volume)")
    try expect(try faceNames(swept.project, of: tube.id).count == 3)

    // A proposal that writes the profile again keeps the splines or is refused.
    func apply(_ fields: [String: Any]) throws -> Project {
        var fields = fields
        fields["resultRef"] = project.features[0].id.uuidString
        fields["plane"] = "XY"
        let item = try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: fields))
        return try project.applying([item])
    }
    let old = profile(project)
    func rewrite(_ points: [[Double]], arcs: [Double] = []) throws -> Project {
        try apply(["type": "create_polygon", "pointsMm": points, "arcsDegrees": arcs, "holesMm": [[Double]]()])
    }
    // As the context writes them, rounded.
    let points = old.vertices.map { [($0.position.x * 1000).rounded() / 1000, ($0.position.y * 1000).rounded() / 1000] }
    let kept = profile(try rewrite(points))
    // The other vertices arrive rounded, so the solver may correct a little.
    try expect(kept.vertices.map(\.id) == old.vertices.map(\.id) && kept.constraints == old.constraints)
    try expect(zip(kept.vertices, old.vertices).allSatisfy { length($0.position - $1.position) < 0.002 })
    try expect(kept.vertices[0].spline?.points.count == 2
        && zip(kept.vertices[0].spline!.points, old.vertices[0].spline!.points).allSatisfy { length($0 - $1) < 0.002 })
    // Without constraints, so that only the spline can refuse.
    var free = old
    free.constraints = nil
    project.features[0].operation = .polygon(free)
    var moved = points
    moved[0] = [-5, 0]
    try rejected("spline") { try rewrite(moved) }
    try rejected("spline") { try rewrite(points, arcs: [30, 0, 0, 0]) }
    try rejected("spline") { try apply(["type": "create_sketch", "profile": "circle", "xMm": 0, "yMm": 0, "radiusMm": 5]) }
}

/// The context of the assistant and of MCP says which sides are splines.
@MainActor
func checkSplineContext() async throws {
    var path = PolygonSketch(openPath: true, vertices: [[0, 0], [60, 0]].map { SketchVertex(position: $0) })
    try path.makeSpline(0, points: [[20, 8]])
    let file = URL.temporaryDirectory.appending(path: "otriform-spline-\(UUID()).otriform")
    try JSONEncoder().encode(Project(features: [Feature(operation: .polygon(path))])).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = Workspace()
    store.open(from: file)
    while store.busy { try await Task.sleep(for: .milliseconds(1)) }
    try expect(store.issue == nil, store.issue ?? "")
    try expect(store.chatContext.contains(#""splines":[{"interpolated":true,"pointsMm":[[20,8]],"side":0}]"#), store.chatContext)
}
