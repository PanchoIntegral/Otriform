import Foundation
import simd

@MainActor
func checkSketchPanel() throws {
    var sketch = PolygonSketch(vertices: ([[0, 0], [40, 0], [40, 20], [0, 20]] as [SIMD2<Double>]).map { SketchVertex(position: $0) })
    sketch.openings = [[10, 10, 3], [30, 10, 4]]
    let p = sketch.vertices.map { $0.id! }, h = sketch.openingIDs!
    func point(_ id: UUID) -> SketchPick { SketchPick(element: .point, id: id) }
    func side(_ i: Int) -> SketchPick { SketchPick(element: .segment, id: p[i]) }
    func circle(_ i: Int) -> SketchPick { SketchPick(element: .circle, id: h[i]) }

    // Every kind can be built from a selection, and adding it does not move what already holds it.
    var arched = sketch
    arched.vertices[1].arcDegrees = 90
    let choices: [(SketchConstraint.Kind, [SketchPick])] = [
        (.coincident, [point(p[0]), point(h[0])]), (.horizontal, [point(p[0]), point(p[1])]),
        (.vertical, [point(p[0]), point(p[3])]), (.parallel, [side(0), side(2)]), (.perpendicular, [side(0), side(3)]),
        (.tangent, [circle(0), side(0)]), (.equal, [circle(0), circle(1)]), (.concentric, [circle(0), side(1)]),
        (.symmetric, [side(0), point(p[2]), point(p[3])]), (.distance, [point(p[1]), point(p[0])]),
        (.angle, [side(0), side(3)]), (.radius, [side(1)]), (.diameter, [circle(1)]),
        (.fixed, [point(h[1])]), (.rigid, [side(2)]), (.smooth, [side(2), side(3)]), (.curvature, [side(3), side(0)])
    ]
    precondition(Set(choices.map(\.0)) == Set(SketchConstraint.Kind.allCases))
    for (kind, picks) in choices {
        guard let made = arched.constraint(kind, from: picks) else { fatalError("No \(kind)") }
        var next = arched
        next.constraints = [made]
        try next.checkConstraints()
        precondition(next.picks(of: made).count == picks.count)
    }
    precondition(arched.constraint(.distance, from: [point(p[0]), point(p[1])])?.value == 40)
    precondition(arched.constraint(.angle, from: [side(0), side(3)])?.value == -90)
    precondition(arched.constraint(.diameter, from: [circle(1)])?.value == 8)
    precondition(arched.constraint(.symmetric, from: [side(0), point(p[2]), point(p[3])])?.refs == [p[2], p[3], p[0]])
    precondition(sketch.constraint(.radius, from: [side(1)]) == nil && sketch.constraint(.equal, from: [side(0), circle(0)]) == nil)
    precondition(sketch.constraint(.horizontal, from: [side(0)]) == nil)

    // Clicks: points before sides, sides and circles by their outline, arcs where they are drawn.
    precondition(sketch.pick(near: [0.2, 0.1], tolerance: 1) == point(p[0]))
    precondition(sketch.pick(near: [30, 10], tolerance: 1) == point(h[1]))
    precondition(sketch.pick(near: [20, 0.5], tolerance: 1) == side(0))
    precondition(sketch.pick(near: [13, 10], tolerance: 1) == circle(0))
    precondition(sketch.pick(near: [20, 10], tolerance: 1) == nil)
    let arc = arched.arc(on: 1)!
    precondition(arched.pick(near: arc.center + [arc.radius, 0], tolerance: 0.5) == side(1))
    precondition(arched.pick(near: arc.center - [arc.radius, 0], tolerance: 0.5) != side(1))

    // Deleting geometry takes its constraints and their formulas with it, so the step is still accepted.
    var ruled = sketch
    ruled.constraints = [sketch.constraint(.distance, from: [point(p[0]), point(p[1])])!,
                         sketch.constraint(.radius, from: [circle(1)])!]
    let formulas = Dictionary(uniqueKeysWithValues: ruled.constraints!.map { ("c.\($0.id.uuidString)", $0.kind == .radius ? "r" : "w") })
    let feature = Feature(operation: .polygon(ruled), formulas: formulas)
    ruled.openings.remove(at: 1)
    precondition(ruled.constraints?.map(\.kind) == [.distance] && feature.formulas(keeping: ruled)?.count == 1)
    var edited = feature
    edited.operation = .polygon(ruled)
    edited.formulas = feature.formulas(keeping: ruled)
    _ = try Kernel.regenerate(Project(features: [edited], variables: "w = 40 mm\nr = 4 mm"))
    ruled.vertices.remove(at: 0)
    ruled.repairReferences(afterRemoving: 0)
    precondition(ruled.constraints == nil && feature.formulas(keeping: ruled) == nil)

    // Each state says what it is without its color.
    func state(_ d: SketchDiagnosis?, _ discarded: Bool = false) -> SketchStatus { SketchStatus(d, discarded: discarded) }
    precondition(state(nil).state == .computing)
    precondition(state(SketchDiagnosis(freedom: 8)).text == "Subdefinido · 8 grados pendientes")
    precondition(state(SketchDiagnosis(freedom: 0)).state == .defined)
    precondition(state(SketchDiagnosis(freedom: 0, redundant: [p[0]])).state == .redundant)
    precondition(state(SketchDiagnosis(freedom: nil)).state == .incompatible)
    precondition(state(SketchDiagnosis(freedom: 2), true).state == .incompatible)
    print("Sketch constraint panel passed.")
}
