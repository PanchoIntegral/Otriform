import Foundation
import OtriformEngine
import simd

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: String = "", line: UInt = #line) throws {
    let passed = try condition()
    if !passed { FileHandle.standardError.write(Data("ProjectionChecks.swift:\(line) \(what)\n".utf8)) }
    precondition(passed, what, line: line)
}

private func throwsError(_ action: () throws -> Any) -> Bool {
    do { _ = try action(); return false } catch { return true }
}

private func profile(_ feature: Feature) -> PolygonSketch {
    guard case .polygon(let sketch) = feature.operation else { fatalError() }
    return sketch
}

/// Acceptance of phase 28, delivery 3, on the model.
func checkProjections() throws {
    var outline = PolygonSketch(vertices: [[0, 0], [100, 0], [100, 60], [0, 60]].map { SketchVertex(position: $0) })
    let sketch = Feature(operation: .polygon(outline))
    let plate = Feature(operation: .extrude(sketch.id, 5))
    var project = Project(features: [sketch, plate])

    func edge(_ project: Project, at x: Float) throws -> UInt32 {
        let lines = try Kernel.bodies(project).first { $0.id == plate.id }!.outlines
        return Dictionary(grouping: lines, by: \.face).first { $0.value.allSatisfy { abs($0.x - x) < 1e-3 && abs($0.z - 5) < 1e-3 } }!.key
    }

    // A hole 10 mm from the projected edge: an auxiliary point stands on the edge, level with the center.
    var hole = Feature(operation: .polygon(PolygonSketch()))
    var draft = try project.projecting(.edge(edge(project, at: 100)), of: plate.id, into: PolygonSketch(), at: hole.id)
    let end = draft.vertices[0].id!
    let foot = try draft.addPoint([100, 30])
    let center = try draft.addCircle([90, 30], radius: 4)
    draft.constraints = [SketchConstraint(kind: .vertical, refs: [foot, end]), SketchConstraint(kind: .horizontal, refs: [foot, center]),
                         SketchConstraint(kind: .distance, refs: [center, foot], value: 10)]
    try draft.solveRelations()
    hole.operation = .polygon(draft)
    let tool = Feature(operation: .extrude(hole.id, 5))
    let cut = Feature(operation: .cut(plate.id, tool.id))
    project.features += [hole, tool, cut]

    let linked = draft.readOnlyIDs
    try expect(linked.contains(end) && !linked.contains(foot) && !linked.contains(center))
    try expect(draft.diagnose().redundant.isEmpty && draft.diagnose().freedom == 2, "\(draft.diagnose())") // Height and radius.
    try expect(throwsError { var copy = draft; try copy.move(0, to: [1, 1]); return copy })
    var untouched = draft
    untouched.removeContour(draft.vertices[0].contour!)
    untouched.removeVertex(0)
    try expect(untouched == draft)

    func check(_ result: (project: Project, bodies: [Body], stops: [UUID: StepStop]), width: Double, line: UInt = #line) throws {
        try expect(result.stops.isEmpty, "\(result.stops.values.map(\.message))", line: line)
        let solved = profile(result.project.features[2])
        try expect(abs(solved.openings[0].x - (width - 10)) < 1e-6, "centro \(solved.openings[0].x)", line: line)
        try expect(abs(result.bodies.last!.volume - (width * 60 - .pi * 16) * 5) < 0.01, "volumen", line: line)
    }
    var result = try Kernel.regenerate(project)
    try check(result, width: 100)
    project = result.project

    func widened(_ project: Project, _ width: Double) -> Project {
        var next = project
        for i in [1, 2] { outline.vertices[i].position.x = width }
        next.features[0].operation = .polygon(outline)
        return next
    }
    outline = profile(project.features[0])
    // In the queue, where only what is affected is made again.
    for width in [150.0, 70] {
        result = try Kernel.queue.sync { try Kernel.regenerate(widened(project, width), from: project) }
        try check(result, width: width)
        project = result.project
    }
    let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
    try expect(saved.schemaVersion == Project.currentVersion && saved.features[2].operation == project.features[2].operation)
    try check(Kernel.regenerate(saved), width: 70)

    // The editor: what can be projected, how the link is named and what it does not offer.
    try expect(project.projectionSources(for: hole.id).map(\.id) == [plate.id])
    try expect(project.projectionSources(for: UUID()).contains { $0.id == cut.id })
    let source = try Kernel.queue.sync { try project.body(of: plate.id) }
    try expect(source.map { !$0.outlines.isEmpty } == true, "cuerpo consumido")
    let shown = profile(project.features[2])
    try expect(shown.entityNames(shown.projections![0]).allSatisfy { $0.hasPrefix("Referencia vinculada") })
    let linkedPoint = SketchPick(element: .point, id: shown.vertices[0].id!)
    try expect(shown.constraint(.fixed, from: [linkedPoint]) == nil && shown.name(linkedPoint).contains("vinculada"))

    // The assistant may write the sketch again, without touching what is projected.
    let now = profile(project.features[2])
    func rewrite(_ points: [SIMD2<Double>]) throws -> Project {
        let item: [String: Any] = ["type": "create_polygon", "resultRef": hole.id.uuidString, "plane": "XY",
                                   "pointsMm": points.map { [$0.x, $0.y] }, "holesMm": now.openings.map { [$0.x, $0.y, $0.z] }]
        let operation = try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: item))
        return try project.applying([operation])
    }
    let points = now.vertices.map(\.position)
    try expect(profile(try rewrite(points).features[2]).projections == now.projections)
    try expect(throwsError { try rewrite([points[0] + [1, 0]] + points.dropFirst()) })

    // Sources have to come before.
    try expect(throwsError { try project.projecting(.edge(1), of: cut.id, into: now, at: hole.id) })
    var cyclic = project, bad = now
    bad.projections![0].body = cut.id
    cyclic.features[2].operation = .polygon(bad)
    try expect(throwsError { try Kernel.regenerate(cyclic) })
    let other = UUID()
    let moved = try project.features[2].operation.replacing(plate.id, with: other)
    try expect(moved.inputs == [other] && profile(Feature(operation: moved)).projections![0].edge == now.projections![0].edge)

    // The edge goes away: the sketch and what follows stop, and reassigning repairs them.
    outline = profile(project.features[0])
    outline.vertices[1] = SketchVertex(position: [120, 0])
    outline.vertices[2] = SketchVertex(position: [120, 60])
    var broken = project
    broken.features[0].operation = .polygon(outline)
    result = try Kernel.queue.sync { try Kernel.regenerate(broken, from: project) }
    try expect(result.stops[hole.id]?.cause == .lost, "\(result.stops)")
    try expect(result.stops[tool.id]?.cause == .dependency(hole.id) && result.stops[cut.id] != nil)
    try expect(result.project.features[2].operation == project.features[2].operation)
    broken = result.project
    let entry = now.projections![0].id
    try expect(broken.projectionProblems(now)[entry]?.cause == .lost)
    let repaired = try broken.projecting(.edge(edge(broken, at: 120)), of: plate.id, into: now, at: hole.id, replacing: entry)
    try expect(repaired.readOnlyIDs == now.readOnlyIDs && repaired.constraints == now.constraints)
    var fixed = broken
    fixed.features[2].operation = .polygon(repaired)
    result = try Kernel.queue.sync { try Kernel.regenerate(fixed, from: broken) }
    try check(result, width: 120)
    try expect(result.project.projectionProblems(profile(result.project.features[2])).isEmpty)

    // Another kind of geometry takes new names, and only the rules about the old ones go.
    let alone = Project(features: Array(result.project.features[0...1]))
    let face = try topFace(alone, plate.id, near: Kernel.bodies(alone)[0].vertices.first { abs($0.z - 5) < 1e-3 }!)
    let traced5 = try result.project.projecting(.face(face), of: plate.id, into: profile(result.project.features[2]), at: hole.id, replacing: entry)
    try expect(traced5.readOnlyIDs.isDisjoint(with: repaired.readOnlyIDs) && traced5.projections?.map(\.id) == [entry])
    try expect(traced5.vertices.count == 6 && traced5.constraints?.map(\.kind) == [.horizontal, .distance])

    var free = profile(result.project.features[2])
    free.unlinkProjection(entry)
    try expect(free.projections == nil && free.readOnlyIDs.isEmpty && free.vertices.map(\.position) == repaired.vertices.map(\.position))
    try free.validate()

    // The outline of a face follows as well, and removing its sketch leaves the body.
    let top = try Kernel.bodies(Project(features: Array(project.features[0...1])))[0].vertices.first { v in
        abs(v.z - 5) < 1e-3
    }!
    let around = Feature(operation: .polygon(PolygonSketch()))
    var two = Project(features: Array(project.features[0...1]))
    var traced = Feature(id: around.id, operation: .polygon(try two.projecting(.face(topFace(two, plate.id, near: top)), of: plate.id,
                                                                               into: PolygonSketch(), at: around.id)))
    try expect(profile(traced).vertices.count == 5 && profile(traced).vertices.allSatisfy { $0.construction == true })
    two.features.append(traced)
    outline = profile(two.features[0])
    for i in [1, 2] { outline.vertices[i].position.x = 200 }
    two.features[0].operation = .polygon(outline)
    // A sketch of construction geometry alone has no profile yet.
    var whole = profile(traced)
    try whole.addCircle([10, 10], radius: 2)
    traced.operation = .polygon(whole)
    two.features[2] = traced
    let followed = try Kernel.regenerate(two)
    try expect(followed.stops.isEmpty && profile(followed.project.features[2]).vertices.map(\.position.x).max() == 200)
    let delete = try JSONDecoder().decode(AgentOperation.self, from: JSONEncoder().encode(["type": "delete_body", "target": around.id.uuidString]))
    try expect(followed.project.applying([delete]).features.map(\.id) == [sketch.id, plate.id])
    try checkProjectionIdentity()
    print("Projections: associativity, stop and repair passed.")
}

/// Following by identity must not stop what can be followed: every face and edge, on every plane, through a change of size.
private func checkProjectionIdentity() throws {
    var holed = PolygonSketch(vertices: [[0, 0], [100, 0], [100, 60], [0, 60]].map { SketchVertex(position: $0) })
    holed.openings = [[20, 30, 5], [70, 30, 8]]
    let outline = Feature(operation: .polygon(holed))
    let plate = Feature(operation: .extrude(outline.id, 5))
    let round = Feature(operation: .cylinder(10, 20))
    var wider = holed
    for i in [1, 2] { wider.vertices[i].position.x = 130 }
    wider.openings = [holed.openings[1], holed.openings[0]] // The same holes, which the engine now meets in another order.
    var stopped: [String] = []
    for (steps, body, changed) in [([outline, plate], plate.id, Feature(id: outline.id, operation: .polygon(wider))),
                                   ([round], round.id, Feature(id: round.id, operation: .cylinder(14, 25)))] {
        var project = try Kernel.regenerate(Project(features: steps)).project
        let drawn = try Kernel.bodies(project).first { $0.id == body }!
        let sources = Set(drawn.vertices.map { $0.face + 1 }).sorted().map(ProjectionSource.face)
            + Set(drawn.outlines.map(\.face)).sorted().map(ProjectionSource.edge)
        var linked: [(feature: Feature, name: String)] = []
        for plane in Plane.allCases {
            for source in sources {
                var blank = PolygonSketch()
                blank.plane = plane
                try blank.addCircle([300, 300], radius: 2)
                var step = Feature(operation: .polygon(blank))
                step.operation = .polygon(try project.projecting(source, of: body, into: blank, at: step.id))
                linked.append((step, "\(source) \(plane.title)"))
            }
        }
        project.features += linked.map(\.feature)
        project = try Kernel.regenerate(project).project
        var next = project
        next.features[next.features.firstIndex { $0.id == changed.id }!] = changed
        let result = try Kernel.regenerate(next, from: project)
        stopped += linked.compactMap { item in result.stops[item.feature.id].map { "\(item.name): \($0.message)" } }
        // Each circle goes on with its own hole.
        for item in linked where body == plate.id {
            let before = profile(project.features.first { $0.id == item.feature.id }!)
            let after = profile(result.project.features.first { $0.id == item.feature.id }!)
            try expect(before.openings.map(\.z) == after.openings.map(\.z), "\(item.name) cambió de hueco")
        }
    }
    try expect(stopped.isEmpty, stopped.joined(separator: "\n"))
}

/// The number of the face that holds a mesh point looking up.
private func topFace(_ project: Project, _ body: UUID, near point: FXVertex) throws -> UInt32 {
    let mesh = try Kernel.bodies(project).first { $0.id == body }!.vertices
    return Dictionary(grouping: mesh, by: \.face).first { $0.value.allSatisfy { abs($0.z - point.z) < 1e-3 } }!.key + 1
}
