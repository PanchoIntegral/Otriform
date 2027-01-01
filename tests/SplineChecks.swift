import Foundation
import simd

// Splines of the sketch (task 28.17). Only the model and the solver: nothing here calls the engine.

private typealias P = SIMD2<Double>

private func close(_ a: P, _ b: P, _ tolerance: Double = 1e-6) -> Bool { length(a-b) <= tolerance }
@discardableResult
private func attempt<T>(_ name: String, _ body: () throws -> T) -> T {
    do { return try body() } catch { fatalError("\(name): \(error.localizedDescription)") }
}
/// The edit must throw and leave the sketch exactly as it was.
private func rejected(_ name: String, _ input: PolygonSketch, _ edit: (inout PolygonSketch) throws -> Void) {
    var result = input
    do { try edit(&result); fatalError("\(name): se aceptó") } catch { precondition(result == input, "\(name): cambió el boceto") }
}

/// G0, G1 and, with `second`, G2 where side `a` ends and side `b` begins.
private func joined(_ name: String, _ s: PolygonSketch, _ a: Int, _ b: Int, second: Bool) {
    let x = s.evaluate(side: a, at: 1), y = s.evaluate(side: b, at: 0)
    precondition(close(x.position, y.position), "\(name): G0")
    precondition(close(x.tangent, y.tangent, 1e-6), "\(name): G1 \(x.tangent) \(y.tangent)")
    if second { precondition(abs(x.curvature - y.curvature) < 1e-6, "\(name): G2 \(x.curvature) \(y.curvature)") }
}

private func checkCurves() {
    let through: [P] = [[0,0],[3,5],[7,-2],[12,4],[20,0]]
    for count in 2...5 {
        let points = Array(through.prefix(count)), curve = SplineCurve(points, interpolated: true)
        precondition(curve.degree == min(3,count-1) && curve.poles.count == count)
        precondition(curve.mults.reduce(0,+) == curve.poles.count + curve.degree + 1 && curve.mults.count == curve.knots.count)
        precondition(zip(curve.knots, curve.knots.dropFirst()).allSatisfy { $0 < $1 })
        for (t, p) in zip(SplineCurve.parameters(points), points) { precondition(close(curve.evaluate(t).position, p, 1e-9), "No pasa por \(p)") }
        let shaped = SplineCurve(points, interpolated: false)
        precondition(shaped.poles == points && close(shaped.evaluate(0).position, points[0]) && close(shaped.evaluate(1).position, points.last!))
    }
    // Derivatives against differences.
    let curve = SplineCurve(through, interpolated: false), h = 1e-5
    for t in [0.1, 0.35, 0.8] {
        let v = curve.evaluate(t), a = curve.evaluate(t-h), b = curve.evaluate(t+h)
        precondition(close(v.first, (b.position-a.position)/(2*h), 1e-4) && close(v.second, (b.first-a.first)/(2*h), 1e-3))
    }
    // An arc: radius 5, counterclockwise and clockwise.
    for sweep in [90.0, -90.0] {
        let arc = PolygonSketch(openPath: true, vertices: [SketchVertex(position: [5,0], arcDegrees: sweep), SketchVertex(position: [0, sweep > 0 ? 5 : -5])])
        let middle = arc.evaluate(side: 0, at: 0.5)
        precondition(abs(length(middle.position) - 5) < 1e-9 && abs(middle.curvature - (sweep > 0 ? 0.2 : -0.2)) < 1e-9)
    }
}

private func checkContinuity() {
    // Straight, spline, arc: G1 at both joints, then G2 against the straight one.
    var s = PolygonSketch(openPath: true, vertices: [
        SketchVertex(position: [0,0], fixed: true), SketchVertex(position: [10,0], fixed: true),
        SketchVertex(position: [30,10], arcDegrees: 90, fixed: true), SketchVertex(position: [40,20], fixed: true)])
    attempt("convertir") { try s.makeSpline(1, points: [[15,4],[20,3],[25,9]]) }
    let free = s.diagnose().freedom!
    precondition(free == 6, "Grados \(free)")
    func rule(_ kind: SketchConstraint.Kind, _ a: Int, _ b: Int) -> SketchConstraint {
        SketchConstraint(kind: kind, refs: [s.vertices[a].id!, s.vertices[b].id!])
    }
    s.constraints = [rule(.curvature,0,1), rule(.smooth,2,1)] // Order of the refs does not matter.
    attempt("continuidad") { try s.solveRelations() }
    joined("recta-spline", s, 0, 1, second: true)
    joined("spline-arco", s, 1, 2, second: false)
    precondition(s.diagnose().freedom == 3 && s.diagnose().incompatible.isEmpty, "\(s.diagnose())")
    attempt("validar") { try s.validate() }
    // Dragging a vertex and a spline point keeps both joints.
    attempt("arrastrar punto") { try s.moveSplinePoint(1, 1, to: [21,6]) }
    joined("arrastre", s, 0, 1, second: true); joined("arrastre", s, 1, 2, second: false)
    attempt("insertar") { try s.insertSplinePoint(1, at: s.evaluate(side: 1, at: 0.5).position) }
    joined("insertar", s, 0, 1, second: true)
    attempt("borrar") { try s.removeSplinePoint(1, 1) }
    joined("borrar", s, 0, 1, second: true)
    let saved = attempt("guardar") { try JSONDecoder().decode(PolygonSketch.self, from: JSONEncoder().encode(s)) }
    precondition(saved == s && saved.constraints == s.constraints)
    // A straight side and an arc never meet in G2.
    var flat = s
    attempt("recta") { try flat.removeSpline(1) }
    flat.constraints = [rule(.curvature,1,2)]
    rejected("G2 recta-arco", flat) { try $0.solveRelations() }
    var apart = s
    apart.constraints = [rule(.smooth,0,2)]
    rejected("no consecutivos", apart) { try $0.solveRelations() }
    // Held geometry: the corner cannot become smooth, and nothing moves.
    var corner = PolygonSketch(openPath: true, vertices: [P(0,0),[10,0],[10,10]].map { SketchVertex(position: $0, fixed: true) })
    corner.constraints = [SketchConstraint(kind: .smooth, refs: [corner.vertices[0].id!, corner.vertices[1].id!])]
    rejected("G1 imposible", corner) { try $0.solveRelations() }
    // Removing the spline drops a continuity the straight side no longer has.
    attempt("volver a recta") { try s.removeSpline(1) }
    precondition(s.vertices[1].spline == nil && s.constraints == nil)
}

private func checkContoursAndEditing() {
    // One vertex, closed, smooth where it returns to itself.
    var loop = PolygonSketch()
    let side = attempt("cerrada") { try loop.addSpline([[0,0],[10,0],[12,8],[2,9]], closed: true, interpolated: false) }
    attempt("validar cerrada") { try loop.validate() }
    precondition(loop.loops.count == 1 && loop.loops[0].points.count == 1 && loop.loops[0].splines[0].side == 0)
    precondition(loop.loops[0].splines[0].curve.poles.count == 5 && loop.hasSide(0) && loop.next(0) == 0)
    let seam = loop.constraint(.curvature, from: [SketchPick(element: .segment, id: side)])!
    loop.constraints = [seam]
    attempt("checkConstraints") { try loop.checkConstraints() }
    attempt("costura") { try loop.solveRelations() }
    joined("costura", loop, 0, 0, second: true)
    var bare = loop
    bare.constraints = nil
    rejected("puntos coincidentes", bare) { try $0.moveSplinePoint(0, 0, to: $0.vertices[0].position) }
    rejected("sin área", loop) { try $0.removeSpline(0) }
    rejected("regla", loop) { try $0.setSegment(0, rule: .horizontal, length: 5) }
    let engine = PolygonSketch.withEngineLoops(loop.loops.map(\.points), loop.loops.map(\.splines)) { spans in
        (spans[0].count, spans[0].splineCount, spans[0].splines![0].poleCount, spans[0].splines![0].mults![0])
    }
    precondition(engine == (1, 1, 5, 4))

    // Two vertices: a spline and a straight side.
    var half = PolygonSketch(vertices: [SketchVertex(position: [0,0]), SketchVertex(position: [10,0])])
    half.vertices[0].spline = SketchSpline(interpolated: true, points: [[5,-4]])
    precondition(half.hasSide(0) && half.hasSide(1))
    attempt("dos vértices") { try half.validate() }
    // Auxiliary and back, with one and with two vertices.
    for var s in [half, loop] {
        s.constraints = nil
        let before = s, id = s.mainID
        attempt("auxiliar") { try s.setConstruction(id, true) }
        precondition(s.loops.isEmpty && s.vertices.count == before.vertices.count+1 && s.hasSplines)
        attempt("normal") { try s.setConstruction(id, false) }
        attempt("validar") { try s.validate() }
        precondition(s.vertices == before.vertices)
    }
    // Removing a vertex of the two leaves one spline with the points of both.
    half.vertices[1].spline = SketchSpline(interpolated: true, points: [[5,4]])
    half.removeVertex(1)
    precondition(half.vertices.count == 1 && half.vertices[0].spline!.points == [[5,-4],[5,4]])
    attempt("fusionada") { try half.validate() }

    // Convert a side and back; rules and constraints that need a straight side go away.
    var square = PolygonSketch(vertices: [P(0,0),[10,0],[10,10],[0,10]].map { SketchVertex(position: $0) })
    square.vertices[1].rule = .perpendicular
    square.constraints = [SketchConstraint(kind: .parallel, refs: [square.vertices[0].id!, square.vertices[2].id!])]
    let original = square
    attempt("spline") { try square.makeSpline(0) }
    precondition(square.constraints == nil && square.vertices[1].rule == .free && square.vertices[0].spline!.points.count == 2)
    precondition(close(square.evaluate(side: 0, at: 0.5).position, [5,0]))
    rejected("recortar", square) { try $0.trimCorner(1, distance: 2) }
    rejected("extender", square) { try $0.extendCorner(1) }
    let at = attempt("insertar") { try square.insertSplinePoint(0, at: [5,-2]) }
    precondition(at == 1 && square.nearest(side: 0, to: [5,-2]).distance < 1e-6)
    attempt("mover") { try square.moveSplinePoint(0, at, to: [5,-3]) }
    attempt("recortar lejos") { var copy = square; try copy.trimCorner(2, distance: 2); precondition(copy.vertices[0].spline != nil) }
    var moved = square
    attempt("mover vértice") { try moved.move(1, to: [12,0]) }
    precondition(moved.vertices[0].spline == square.vertices[0].spline && moved.vertices[1].position == [12,0])
    for _ in 0..<3 { attempt("borrar punto") { try square.removeSplinePoint(0, 0) } }
    precondition(square.vertices[0].spline == nil && square.vertices.map(\.position) == original.vertices.map(\.position))

    // A rewrite by points keeps the names and the splines.
    var old = original
    old.vertices[1].rule = .free
    attempt("spline") { try old.makeSpline(0) }
    var written = PolygonSketch(vertices: old.vertices.map { SketchVertex(position: $0.position) })
    written.keepIDs(of: old)
    precondition(written.vertices.map(\.id) == old.vertices.map(\.id) && written.vertices[0].spline == old.vertices[0].spline)
    var lone = PolygonSketch(vertices: [SketchVertex(position: [0,0])])
    lone.vertices[0].spline = SketchSpline(interpolated: true, points: [[4,0],[0,4]])
    var again = PolygonSketch(vertices: [SketchVertex(position: [0,0])])
    again.keepIDs(of: lone)
    precondition(again == lone && again.vertices[0].id == lone.vertices[0].id)
}

func checkSplines() {
    checkCurves()
    checkContinuity()
    checkContoursAndEditing()
    print("Spline model and continuity checks passed.")
}
