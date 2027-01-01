import Foundation
import simd

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: String = "", line: UInt = #line) throws {
    let passed = try condition()
    if !passed { FileHandle.standardError.write(Data("AgentContextChecks.swift:\(line) \(what)\n".utf8)) }
    precondition(passed, what, line: line)
}

private func operation(_ fields: [String: Any]) throws -> AgentOperation {
    try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: fields))
}

/// Task 28.26: what the assistant and MCP are told about phase 28, and what they are not allowed to destroy.
@MainActor
func checkAgentContext() async throws {
    // A side with its length given twice (a document cannot hold two that disagree), and a second region beside it with construction geometry.
    var clash = PolygonSketch(vertices: [[0, 0], [40, 0], [40, 20], [0, 20]].map { SketchVertex(position: $0) })
    try clash.addContour([[60, 0], [80, 0], [80, 20]])
    _ = try clash.addLine([0, 40], [40, 40])
    _ = try clash.addCircle([90, 40], radius: 3, construction: true)
    let ends = [clash.vertices[0].id!, clash.vertices[1].id!]
    clash.constraints = [SketchConstraint(kind: .distance, refs: ends, value: 40), SketchConstraint(kind: .distance, refs: ends, value: 40)]
    let sketch = Feature(operation: .polygon(clash))
    let course = Feature(operation: .path3D(try Path3D(points: [
        Path3DPoint(position: [0, 0, 0], spline: Path3DSpline(points: [[10, 5, 5]])), Path3DPoint(position: [30, 0, 10])
    ])))
    let ruled = Feature(operation: .polygon(PolygonSketch.slot))
    // A profile with one edge of a plate beside it: a sketch needs a contour of its own to open.
    let base = Feature(operation: .polygon(PolygonSketch(vertices: [[0, 0], [10, 0], [10, 10], [0, 10]].map { SketchVertex(position: $0) })))
    let plate = Feature(operation: .extrude(base.id, 5))
    let own = PolygonSketch(vertices: [[20, 0], [30, 0], [30, 10]].map { SketchVertex(position: $0) })
    var traced = Feature(operation: .polygon(own))
    let start = Project(features: [base, plate])
    // Along the top, not one that only ends there: seen end-on, that is a single point.
    let edge = try Dictionary(grouping: Kernel.bodies(start)[0].outlines, by: \.face)
        .filter { $0.value.allSatisfy { abs($0.z - 5) < 1e-3 } }.keys.min()!
    traced.operation = .polygon(try start.projecting(.edge(edge), of: plate.id, into: own, at: traced.id))
    let project = Project(features: [sketch, course, ruled, base, plate, traced])

    let file = URL.temporaryDirectory.appending(path: "otriform-agent-\(UUID()).otriform")
    try JSONEncoder().encode(project).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = Workspace()
    store.open(from: file)
    while store.busy { try await Task.sleep(for: .milliseconds(1)) }
    try expect(store.issue == nil, store.issue ?? "")
    let context = try JSONSerialization.jsonObject(with: Data(store.chatContext.utf8)) as! [String: Any]
    let items = context["features"] as! [[String: Any]]

    let first = items[0], definition = first["definition"] as! [String: Any]
    try expect(definition["state"] as? String == "redundant" && (definition["constraints"] as? [String])?.isEmpty == false, "\(definition)")
    try expect(first["regionCount"] as? Int == 2 && (first["pointIds"] as? [String])?.count == 9, "\(first)")
    try expect((first["contours"] as? [[String: Any]])?.compactMap { $0["count"] as? Int } == [4, 3, 2], "\(first)")
    try expect((first["constructionHoles"] as? [Int]) == [0] && first["pathType"] == nil)
    let second = items[1]
    try expect(second["pathType"] as? String == "3d" && (second["path3D"] as? [[String: Any]])?.count == 2, "\(second)")
    try expect((second["path3D"] as! [[String: Any]])[0]["splineMm"] as? [[Double]] == [[10, 5, 5]])
    let third = items[2]["definition"] as! [String: Any]
    try expect(third["freedom"] as? Int != nil && items[2]["pointIds"] == nil, "\(third)")
    try expect((items[5]["projected"] as? [String: Any])?["points"] as? [Int] == [3, 4], "\(items[5])")

    // A 3D path is swept by its id; nothing writes it again.
    let swept = try project.applying([try operation(["type": "sweep", "target": course.id.uuidString, "radiusMm": 1, "resultRef": "t"])])
    try expect(Kernel.regenerate(swept, from: project).stops[swept.features.last!.id] == nil)
    func refused(_ part: String, _ fields: [String: Any], line: UInt = #line) throws {
        do {
            _ = try Kernel.regenerate(project.applying([try operation(fields)]), from: project)
        } catch {
            return try expect(error.localizedDescription.contains(part), error.localizedDescription, line: line)
        }
        try expect(false, "accepted", line: line)
    }
    let box: [String: Any] = ["type": "create_box", "widthMm": 1, "lengthMm": 1, "heightMm": 1]
    try refused("trayectoria 3D", box.merging(["resultRef": course.id.uuidString]) { $1 })
    // The rules written on the vertices are restrictions too.
    try refused("restricciones", box.merging(["resultRef": ruled.id.uuidString]) { $1 })
    // No operation chooses a region.
    var two = clash
    two.constraints = nil
    let both = Project(features: [Feature(operation: .polygon(two))])
    do {
        _ = try Kernel.regenerate(both.applying([try operation(["type": "extrude", "target": both.features[0].id.uuidString,
                                                                "heightMm": 5, "resultRef": "e"])]), from: both)
        try expect(false, "accepted")
    } catch { try expect(error.localizedDescription.contains("regiones"), error.localizedDescription) }
    print("Assistant context and refusals for phase 28 passed.")
}
