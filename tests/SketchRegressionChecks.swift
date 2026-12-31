import Foundation
import simd

// QA 28.05. Every check runs; the failures are listed together at the end.
@MainActor
func checkSketchRegressions() throws {
    typealias P = SIMD2<Double>
    typealias C = SketchConstraint
    var failures: [String] = []
    func expect(_ holds: Bool, _ name: String) { if !holds { failures.append(name) } }
    func rectangle(holes: [SIMD3<Double>] = []) -> PolygonSketch {
        var result = PolygonSketch(vertices: ([[0, 0], [40, 0], [40, 20], [0, 20]] as [P]).map { SketchVertex(position: $0) })
        result.openings = holes
        return result
    }
    func ruled(_ sketch: PolygonSketch, _ kind: C.Kind, _ id: UUID) -> PolygonSketch {
        var result = sketch
        result.constraints = [C(kind: kind, refs: [id])]
        return result
    }
    /// What the editor does with an edit: apply, solve, and keep the previous sketch if either throws.
    func edit(_ sketch: PolygonSketch, _ update: (inout PolygonSketch) throws -> Void) -> PolygonSketch {
        var next = sketch
        do { try update(&next); try next.solveRelations() } catch { return sketch }
        return next
    }

    // Permanent constraints must survive the numeric fields of the editor.
    let box = rectangle()
    let p = box.vertices.map { $0.id! }
    let rigid = ruled(box, .rigid, p[0])
    var after = edit(rigid) { try $0.setSegment(0, rule: .free, length: 55) }
    expect(length(after.vector(0) - box.vector(0)) < 1e-6, "Rigidez: el campo Cuerda cambió la longitud")
    after = edit(rigid) { try $0.orient(0, degrees: 30) }
    expect(length(after.vector(0) - box.vector(0)) < 1e-6, "Rigidez: el campo Dirección giró el segmento")
    after = edit(ruled(box, .fixed, p[1])) { try $0.setSegment(0, rule: .free, length: 55) }
    expect(after.vertices[1].position == box.vertices[1].position, "Punto fijo: el campo Cuerda movió el punto")
    let holed = rectangle(holes: [[10, 10, 3]])
    let pinned = ruled(holed, .fixed, holed.openingIDs![0])
    after = edit(pinned) { $0.openings[0].x = 25 }
    expect(after.openings == pinned.openings, "Punto fijo: el campo Centro U movió el hueco")
    after = edit(pinned) { $0.openings[0].z = 6 }
    expect(after.openings == pinned.openings, "Punto fijo: el campo Radio cambió el hueco")

    // Trimming rejects the legacy fixed point and rigid side; the constraints must protect the same.
    after = edit(ruled(box, .fixed, p[1])) { try $0.trimCorner(1, distance: 2) }
    expect(after.vertices.count == 4 && after.constraints?.count == 1, "Recortar eliminó una restricción Punto fijo")
    after = edit(rigid) { try $0.trimCorner(1, distance: 2) }
    expect(length(after.vector(0) - box.vector(0)) < 1e-6, "Recortar acortó un segmento con Rigidez")

    // F3: the side merged by deleting a point does not inherit the constraints of either side.
    var merged = box
    merged.constraints = [C(kind: .parallel, refs: [p[0], p[2]])]
    merged.removeVertex(1)
    try merged.solveRelations()
    expect(merged.constraints == nil && merged.vertices.map(\.position) == [[0, 0], [40, 20], [0, 20]],
           "Eliminar punto trasladó una restricción al segmento fusionado")
    var appended = ruled(box, .rigid, p[3])
    appended.appendVertex([-5, 10])
    expect(appended.constraints == nil, "Añadir punto conservó la rigidez del lado dividido")

    // What the panel offers, the solver must accept as a reference.
    if let offered = box.constraint(.symmetric, from: [SketchPick(element: .point, id: p[0]), SketchPick(element: .point, id: p[1]),
                                                       SketchPick(element: .segment, id: p[0])]) {
        var next = box
        next.constraints = [offered]
        do { try next.solveRelations() }
        catch { expect(!error.localizedDescription.contains("no existe"), "Simetría: el panel ofrece una que el solucionador no admite") }
    }

    // Sides and second diagonals of a regular polygon form a rigid body: 3 degrees of freedom, 1 with a fixed point.
    for count in [32, 64, 128] {
        var profile = PolygonSketch.regular(count, radius: 200)
        let v = profile.vertices.map { $0.id! }
        profile.constraints = [1, 2].flatMap { k in (0..<count).map { i in
            C(kind: .distance, refs: [v[i], v[(i+k) % count]], value: length(profile.vertices[(i+k) % count].position - profile.vertices[i].position))
        } }
        let free = profile.diagnose().freedom
        profile.constraints!.append(C(kind: .fixed, refs: [v[0]]))
        let held = profile.diagnose().freedom
        expect(free == 3 && held == 1, "Grados de libertad con \(count) vértices: \(free ?? -1) y \(held ?? -1), no 3 y 1")
    }

    // Volumes follow a dimension bound to a variable, there and back, and after reopening.
    var plate = PolygonSketch(vertices: ([[0, 0], [100, 0], [100, 60], [0, 60]] as [P]).map { SketchVertex(position: $0) })
    plate.openings = [[50, 30, 5]]
    let c = plate.vertices.map { $0.id! }
    let width = C(kind: .distance, refs: [c[0], c[1]], value: 100)
    plate.constraints = [C(kind: .horizontal, refs: [c[0], c[1]]), C(kind: .vertical, refs: [c[1], c[2]]),
                         C(kind: .horizontal, refs: [c[2], c[3]]), C(kind: .vertical, refs: [c[3], c[0]]),
                         C(kind: .fixed, refs: [c[0]]), width, C(kind: .distance, refs: [c[1], c[2]], value: 60)]
    let outline = Feature(operation: .polygon(plate), formulas: ["c.\(width.id.uuidString)": "ancho"])
    var project = Project(features: [outline, Feature(operation: .extrude(outline.id, 10))], variables: "ancho = 100 mm")
    for millimetres in [100.0, 150, 100] {
        project.variables = "ancho = \(millimetres) mm"
        let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        let result = try Kernel.regenerate(saved)
        project = result.0
        expect(abs(result.1[0].volume - (millimetres * 600 - .pi * 250)) < 0.001, "Volumen con ancho \(millimetres)")
    }

    // Old rules on the vertices together with new constraints, and an open path.
    var mixed = rectangle()
    mixed.vertices[0].rule = .horizontal
    (mixed.vertices[1].rule, mixed.vertices[1].reference) = (.perpendicular, 0)
    let m = mixed.vertices.map { $0.id! }
    mixed.constraints = [C(kind: .distance, refs: [m[0], m[1]], value: 60), C(kind: .equal, refs: [m[0], m[1]])]
    try mixed.solveRelations()
    try mixed.validate()
    expect(abs(length(mixed.vector(0)) - 60) < 1e-6 && abs(length(mixed.vector(1)) - 60) < 1e-6, "Reglas antiguas y nuevas")
    var path = PolygonSketch(openPath: true, vertices: ([[0, 0], [10, 1], [20, 10]] as [P]).map { SketchVertex(position: $0) })
    let q = path.vertices.map { $0.id! }
    path.constraints = [C(kind: .horizontal, refs: [q[0], q[1]]), C(kind: .perpendicular, refs: [q[0], q[1]])]
    try path.solveRelations()
    try path.validate()
    expect(path.diagnose().freedom == 4, "Trayectoria abierta: grados de libertad")

    guard failures.isEmpty else { throw CADFailure.message("Regresiones 28.05:\n- " + failures.joined(separator: "\n- ")) }
    print("QA 28.05 regressions passed.")
}
