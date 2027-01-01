import Foundation
import simd

// Regions in solid operations (README-FASE-28.md, task 28.09).

private func rectangle(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [SIMD2<Double>] {
    [[x, y], [x+w, y], [x+w, y+h], [x, y+h]]
}

@MainActor
func checkRegions() throws {
    func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
    func run(_ features: [Feature]) throws -> (Project, [Body], [UUID: StepStop]) {
        try Kernel.regenerate(Project(features: features))
    }
    func rejected(_ part: String, _ action: () throws -> Void) {
        do { try action(); preconditionFailure("Accepted: \(part)") }
        catch { precondition(error.localizedDescription.contains(part), "\(part) / \(error.localizedDescription)") }
    }

    var plate = PolygonSketch(vertices: rectangle(0, 0, 100, 60).map { SketchVertex(position: $0) })
    let inner = try plate.addContour(rectangle(30, 20, 40, 20))
    let outline = Feature(operation: .polygon(plate))
    let extrusion = Feature(operation: .extrude(outline.id, 10))
    let made = try run([outline, extrusion])
    precondition(made.2.isEmpty && close(made.1[0].volume, 52000), "\(made.1.map(\.volume))")

    // Both directions, and a construction line across changes nothing.
    var lined = plate
    try lined.addLine([-10, -10], [110, 70])
    try lined.addCircle([50, 30], radius: 90, construction: true)
    let drawn = Feature(operation: .polygon(lined))
    let value1 = try run([drawn, Feature(operation: .twoSided(drawn.id, 6, 4))])
    precondition(close(value1.1[0].volume, 52000))

    // Two regions: one operation and one body each, and none without choosing.
    var two = plate
    let apart = try two.addContour(rectangle(200, 0, 10, 10))
    let round = try two.addCircle([300, 0], radius: 5)
    var both = Feature(operation: .polygon(two))
    let first = Feature(operation: .extrude(both.id, 10), regions: [PolygonSketch.mainContour])
    var second = Feature(operation: .extrude(both.id, 10), regions: [apart])
    let third = Feature(operation: .extrude(both.id, 10), regions: [round])
    let separate = try run([both, first, second, third])
    precondition(separate.2.isEmpty && separate.1.count == 3)
    precondition(zip(separate.1.map(\.volume), [52000, 1000, 250 * Double.pi]).allSatisfy(close), "\(separate.1.map(\.volume))")
    let unchosen = try run([both, Feature(operation: .extrude(both.id, 10))])
    precondition(unchosen.1.isEmpty && unchosen.2.values.map(\.cause) == [.ambiguous])

    // A circle outside the only contour is a region of its own.
    var beside = plate
    beside.removeContour(inner)
    try beside.addCircle([300, 0], radius: 5)
    let pair = Feature(operation: .polygon(beside))
    let alone = try run([pair, Feature(operation: .extrude(pair.id, 10), regions: [beside.boreIDs[0]])])
    precondition(close(alone.1[0].volume, 250 * Double.pi))

    // Deleting the used region stops the step and what rests on it; choosing another repairs it.
    var fewer = two
    fewer.removeContour(apart)
    both.operation = .polygon(fewer)
    let moved = Feature(operation: .transform(second.id, Placement(x: 1)))
    let stopped = try run([both, second, moved])
    precondition(stopped.1.isEmpty && stopped.2[second.id]?.cause == .lost && stopped.2[moved.id]?.cause == .dependency(second.id))
    second.regions = [round]
    let value2 = try run([both, second, moved])
    precondition(value2.2.isEmpty)

    // Names go by point: a face chosen while there were two regions is still there with one.
    var twoRegions = plate
    let extra = try twoRegions.addContour(rectangle(200, 0, 10, 10))
    let sheet = Feature(operation: .polygon(twoRegions))
    let body = Feature(operation: .extrude(sheet.id, 10), regions: [PolygonSketch.mainContour])
    var checked = 0
    for face in 1...10 as ClosedRange<UInt32> {
        let chamfer = Feature(operation: .detail(body.id, Detail(kind: .chamfer, face: face, edge: 0), 1))
        // Not every face takes a chamfer.
        guard let pinned = try? run([sheet, body, chamfer]), pinned.2.isEmpty else { continue }
        var alone = pinned.0.features, kept = twoRegions
        kept.removeContour(extra)
        alone[0].operation = .polygon(kept)
        let same = try run(alone)
        precondition(same.2.isEmpty && close(same.1[0].volume, pinned.1[0].volume), "cara \(face)")
        checked += 1
    }
    precondition(checked >= 6, "solo \(checked) caras")

    // Revolution and cut.
    var ring = PolygonSketch(vertices: rectangle(10, 0, 10, 10).map { SketchVertex(position: $0) })
    try ring.addContour(rectangle(12, 2, 4, 4))
    ring.plane = .xz
    let section = Feature(operation: .polygon(ring))
    let turned = try run([section, Feature(operation: .revolve(section.id, 360))])
    precondition(close(turned.1[0].volume, 2 * Double.pi * (15 * 100 - 14 * 16)), "\(turned.1[0].volume)")
    let box = Feature(operation: .box(100, 60, 20))
    var pocket = PolygonSketch(vertices: rectangle(-20, -10, 40, 20).map { SketchVertex(position: $0) })
    try pocket.addContour(rectangle(-10, -5, 20, 10))
    let top = try (1...6 as ClosedRange<UInt32>).first { face in
        pocket.support = SketchSupport(body: box.id, face: face)
        let mark = Feature(operation: .polygon(pocket))
        let cut = try run([box, mark, Feature(operation: .relief(mark.id, 5, true))])
        return close(cut.1[0].volume, 120000 - 600 * 5)
    }
    precondition(top != nil, "corte sobre cara")

    // Version 13, a constraint on a construction line, and auxiliary circles in a loft.
    var guided = PolygonSketch(vertices: rectangle(0, 0, 10, 10).map { SketchVertex(position: $0) })
    let guide = try guided.addLine([0, 20], [10, 20])
    guided.constraints = [SketchConstraint(kind: .parallel, refs: [guided.vertices[0].id!, guide])]
    try guided.checkConstraints()
    try guided.addCircle([5, 5], radius: 20, construction: true)
    let low = Feature(operation: .polygon(guided))
    let lofted = try run([low, Feature(operation: .polygon(PolygonSketch.regular(4, radius: 5))),
                          Feature(operation: .box(1, 1, 1))])
    precondition(lofted.0.schemaVersion == Project.currentVersion)
    let value3 = try run([low, Feature(operation: .polygon(guided)), Feature(operation: .box(1, 1, 1))])
    precondition(close(value3.1[0].volume, 1))
    var high = guided
    high.constraints = nil
    let upper = Feature(operation: .polygon(high))
    let value4 = try run([low, upper, Feature(operation: .loft(low.id, upper.id, 10))])
    precondition(close(value4.1[0].volume, 1000))

    // A rewrite must not destroy contours or construction geometry.
    let current = made.0
    let step = current.features[0].id.uuidString
    func rewrite(_ points: [SIMD2<Double>]) throws -> Project {
        let fields: [String: Any] = ["type": "create_polygon", "resultRef": step, "plane": "XY",
                                     "pointsMm": points.map { [$0.x, $0.y] }]
        let item = try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: fields))
        return try current.applying([item])
    }
    let all = rectangle(0, 0, 100, 60) + rectangle(30, 20, 40, 20)
    guard case .polygon(let again) = try rewrite(all).features[0].operation else { preconditionFailure() }
    precondition(again.loops.map(\.id) == [PolygonSketch.mainContour, inner])
    rejected("contornos") { _ = try rewrite(rectangle(0, 0, 100, 60)) }
    print("Regions: extrusion, revolution, cut, choice, repair and names passed.")
}
