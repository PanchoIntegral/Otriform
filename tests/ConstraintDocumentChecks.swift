import Foundation
import simd

@MainActor
func checkConstraintDocuments() async throws {
    var sketch = PolygonSketch(vertices: ([[0, 0], [40, 0], [40, 20], [0, 20]] as [SIMD2<Double>]).map { SketchVertex(position: $0) })
    sketch.openings = [[20, 10, 3]]
    let p = sketch.vertices.map { $0.id! }, hole = sketch.openingIDs![0]
    let width = SketchConstraint(kind: .distance, refs: [p[0], p[1]], value: 40)

    func project(_ profile: PolygonSketch, formulas: [String: String]? = nil, variables: String? = nil) -> Project {
        let outline = Feature(operation: .polygon(profile), formulas: formulas)
        return Project(features: [outline, Feature(operation: .extrude(outline.id, 5))], variables: variables)
    }
    func constrained(_ list: [SketchConstraint]) -> PolygonSketch {
        var result = sketch
        result.constraints = list
        return result
    }
    func profile(_ project: Project) -> PolygonSketch {
        guard case .polygon(let result) = project.features[0].operation else { fatalError("Not a profile") }
        return result
    }
    func rejected(_ part: String, _ action: () throws -> Void) {
        do { try action(); preconditionFailure("Accepted: \(part)") }
        catch { precondition(error.localizedDescription.contains(part), "\(part) / \(error.localizedDescription)") }
    }

    // Version 11 opens as it was.
    var old = project(sketch)
    old.schemaVersion = 11
    precondition(Project.currentVersion == 19)
    let opened = try Kernel.regenerate(JSONDecoder().decode(Project.self, from: JSONEncoder().encode(old))).0
    precondition(profile(opened) == sketch && profile(opened).vertices.map(\.id) == p && profile(opened).openingIDs == [hole])
    precondition(profile(opened).constraints == nil && opened.features.map(\.id) == old.features.map(\.id))

    let good = constrained([width, SketchConstraint(kind: .horizontal, refs: [p[0], p[1]]),
                            SketchConstraint(kind: .radius, refs: [hole], value: 3),
                            SketchConstraint(kind: .symmetric, refs: [p[0], p[1], p[1]])])
    // The symmetry above is only structurally valid, so it is checked without solving.
    try good.checkConstraints()
    let base = constrained(Array(good.constraints!.prefix(3)))
    let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project(base)))
    let reopened = try Kernel.regenerate(saved).0
    precondition(profile(reopened).constraints == base.constraints)

    let bad: [(String, [SketchConstraint])] = [
        ("referencias", [SketchConstraint(kind: .horizontal, refs: [p[0], UUID()])]),
        ("referencias", [SketchConstraint(kind: .parallel, refs: [p[0], hole])]),
        ("referencias", [SketchConstraint(kind: .radius, refs: [p[0]], value: 3)]),
        ("referencias", [SketchConstraint(kind: .coincident, refs: [p[0], p[0]])]),
        ("referencias", [SketchConstraint(kind: .fixed, refs: [])]),
        ("repetida", [width, width]),
        ("rango", [SketchConstraint(kind: .distance, refs: [p[0], p[1]], value: .nan)]),
        ("rango", [SketchConstraint(kind: .distance, refs: [p[0], p[1]])]),
        ("rango", [SketchConstraint(kind: .angle, refs: [p[0], p[1]], value: 181)]),
        ("no admite", [SketchConstraint(kind: .vertical, refs: [p[1], p[2]], value: 1)]),
        ("Máximo", (0...512).map { _ in SketchConstraint(kind: .fixed, refs: [p[0]]) })
    ]
    for (part, list) in bad { rejected(part) { try constrained(list).checkConstraints() } }
    // Refused on opening as well, also when the step is suppressed.
    var broken = project(constrained(bad[0].1))
    broken.features[0].suppressed = true
    broken.features[1].suppressed = true
    rejected("referencias") { _ = try Kernel.regenerate(broken) }
    var open = PolygonSketch(openPath: true, vertices: [SketchVertex(position: [0, 0]), SketchVertex(position: [5, 0])])
    open.constraints = [SketchConstraint(kind: .rigid, refs: [open.vertices[1].id!])]
    rejected("referencias") { try open.checkConstraints() }

    // Dimensions follow variables.
    let key = "c.\(width.id.uuidString)"
    let driven = project(constrained([width]), formulas: [key: "ancho"], variables: "ancho = 40 mm")
    let same = try Kernel.regenerate(driven).0
    precondition(profile(same).constraints == [width])
    rejected("circular") {
        var loop = driven
        loop.variables = "ancho = largo\nlargo = ancho"
        _ = try Kernel.regenerate(loop)
    }
    rejected("inexistente") { _ = try Kernel.regenerate(project(sketch, formulas: [key: "40"])) }
    rejected("Unidad") { _ = try Operation.polygon(constrained([width])).resolving([key: "3°"], in: Variables(nil)) }
    rejected("rango") { _ = try Operation.polygon(constrained([width])).resolving([key: "-1"], in: Variables(nil)) }
    let many = (0..<17).map { _ in SketchConstraint(kind: .distance, refs: [p[0], p[1]], value: 40) }
    let formulas = Dictionary(uniqueKeysWithValues: many.map { ("c.\($0.id.uuidString)", "40") })
    _ = try Operation.polygon(constrained(many)).resolving(formulas, in: Variables(nil))
    rejected("Demasiadas") { _ = try Operation.box(1, 1, 1).resolving(formulas, in: Variables(nil)) }

    // A changed dimension solves the sketch: a locked length that was off shows it, whatever solver there is.
    let height = SketchConstraint(kind: .distance, refs: [p[1], p[2]], value: 20)
    var unsolved = constrained([height])
    unsolved.vertices[2].lockedLength = 30
    let untouched = try Operation.polygon(unsolved).resolving(["c.\(height.id.uuidString)": "20"], in: Variables(nil))
    precondition(untouched == .polygon(unsolved))
    guard case .polygon(let solved) = try Operation.polygon(unsolved).resolving(["c.\(height.id.uuidString)": "25"], in: Variables(nil))
    else { preconditionFailure() }
    precondition(solved.constraints?[0].value == 25 && abs(length(solved.vector(2)) - 30) < 1e-6)

    // A proposal that writes the profile again keeps the constraints or is refused.
    let current = try Kernel.regenerate(project(base)).0
    let step = current.features[0].id.uuidString
    func apply(_ fields: [String: Any], to project: Project = current) throws -> Project {
        let item = try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: fields))
        return try project.applying([item])
    }
    func rewrite(_ points: [[Double]], holes: [[Double]] = [[20, 10, 3]]) throws -> Project {
        try apply(["type": "create_polygon", "resultRef": step, "plane": "XY", "pointsMm": points, "holesMm": holes])
    }
    let corners: [[Double]] = [[0, 0], [40, 0], [40, 20], [0, 20]]
    let kept = profile(try rewrite(corners))
    precondition(kept.constraints == base.constraints && kept.vertices.map(\.id) == p && kept.openingIDs == [hole])
    rejected("conservar las restricciones") { _ = try rewrite(corners, holes: []) }
    rejected("conservar las restricciones") { _ = try rewrite([[100, 100], [90, 130], [80, 100]]) }
    rejected("restricciones") {
        _ = try apply(["type": "create_sketch", "resultRef": step, "plane": "XY", "profile": "circle",
                       "xMm": 0, "yMm": 0, "radiusMm": 5])
    }
    // The model may write the id of a dimension in lowercase.
    let linked = try apply(["type": "set_formula", "target": step, "parameter": key.lowercased(), "expression": "40"])
    precondition(linked.features[0].formulas == [key: "40"] && linked.schemaVersion == Project.currentVersion)
    var twins = sketch
    twins.openings = [[20, 10, 3], [20, 10, 3]]
    let survivor = twins.openingIDs![1]
    twins.constraints = [SketchConstraint(kind: .radius, refs: [twins.openingIDs![0]], value: 3)]
    twins.removeOpening(0)
    precondition(twins.openingIDs == [survivor] && twins.constraints?.isEmpty != false)
    print("Constraint documents: version 16, validation, formulas and proposals passed.")
}
