import Foundation
import simd

// Three-dimensional paths (task 28.21). Only the model: nothing here calls the engine.

private typealias P = SIMD3<Double>

private func close(_ a: P, _ b: P, _ tolerance: Double = 1e-8) -> Bool { length(a-b) <= tolerance }
private func attempt<T>(_ name: String, _ body: () throws -> T) -> T {
    do { return try body() } catch { fatalError("\(name): \(error.localizedDescription)") }
}
/// The edit must throw and leave the path exactly as it was.
private func rejected(_ name: String, _ input: Path3D, _ edit: (inout Path3D) throws -> Void) {
    var result = input
    do { try edit(&result); fatalError("\(name): se aceptó") } catch { precondition(result == input, "\(name): cambió") }
}
private func invalid(_ name: String, _ points: [Path3DPoint]) {
    precondition((try? Path3D(points: points)) == nil, "\(name): se construyó")
}
private func joined(_ name: String, _ path: Path3D, _ i: Int, _ expected: P? = nil) {
    func end(_ side: Int, _ t: Double) -> (position: P, tangent: P) {
        if let curve = path.curve(side: side) { let v = curve.evaluate(t); return (v.position, normalize(v.first)) }
        let a = path.points[side].position, b = path.points[side+1].position
        return (a + (b-a)*t, normalize(b-a))
    }
    let x = end(i-1, 1), y = end(i, 0)
    precondition(close(x.position, y.position) && close(x.tangent, y.tangent), "\(name): \(x.tangent) \(y.tangent)")
    if let expected { precondition(close(x.tangent, normalize(expected)), "\(name): dirección \(x.tangent)") }
}

func checkPath3D() {
    let a: P = [0,0,0], b: P = [100,0,0]
    let straight = attempt("recta") { try Path3D(points: [Path3DPoint(position: a), Path3DPoint(position: b)]) }
    precondition(!straight.hasSplines && straight.curve(side: 0) == nil)

    invalid("un punto", [Path3DPoint(position: a)])
    invalid("no finito", [Path3DPoint(position: a), Path3DPoint(position: [.nan,0,0])])
    invalid("infinito", [Path3DPoint(position: a), Path3DPoint(position: [0,.infinity,0])])
    invalid("fuera de rango", [Path3DPoint(position: a), Path3DPoint(position: [0,0,10001])])
    invalid("longitud cero", [Path3DPoint(position: a), Path3DPoint(position: a)])
    invalid("cerrada", [Path3DPoint(position: a), Path3DPoint(position: b), Path3DPoint(position: a)])
    invalid("spline vacía", [Path3DPoint(position: a, spline: Path3DSpline(points: [])), Path3DPoint(position: b)])
    invalid("spline repetida", [Path3DPoint(position: a, spline: Path3DSpline(points: [a])), Path3DPoint(position: b)])
    invalid("spline en el último", [Path3DPoint(position: a), Path3DPoint(position: b, spline: Path3DSpline(points: [[1,1,1]]))])
    invalid("tangente entre rectas", [Path3DPoint(position: a), Path3DPoint(position: b, tangent: true), Path3DPoint(position: [100,50,0])])
    let line = { (n: Int) in (0..<n).map { Path3DPoint(position: [Double($0),0,0]) } }
    precondition((try? Path3D(points: line(128))) != nil)
    invalid("129 puntos", line(129))
    var full = line(127)
    full[0].spline = Path3DSpline(points: [[0.5,1,0],[0.7,1,0]])
    invalid("129 con splines", full)

    // Straight, spline, spline, straight, in both modes, tangent at the three joints.
    for interpolated in [true, false] {
        for count in 1...3 {
            let first: [P] = Array([[115,10,5],[130,20,20],[140,35,30]].prefix(count))
            let second: [P] = Array([[150,60,50],[140,70,65],[125,75,70]].prefix(count))
            var path = attempt("espacial") { try Path3D(points: [
                Path3DPoint(position: a),
                Path3DPoint(position: b, spline: Path3DSpline(interpolated: interpolated, points: first)),
                Path3DPoint(position: [145,45,40], spline: Path3DSpline(interpolated: interpolated, points: second)),
                Path3DPoint(position: [100,80,80]),
                Path3DPoint(position: [50,80,80])]) }
            for i in 1...3 { attempt("marcar") { try path.setTangent(i, true) } }
            joined("recta-spline", path, 1, [1,0,0])
            joined("spline-spline", path, 2)
            joined("spline-recta", path, 3, [-1,0,0])
            for side in 1...2 {
                let curve = path.curve(side: side)!
                precondition(curve.mults.reduce(0,+) == curve.poles.count + curve.degree + 1 && curve.mults.count == curve.knots.count)
                precondition(close(curve.poles[0], path.points[side].position) && close(curve.poles.last!, path.points[side+1].position))
                if interpolated {
                    let through = [path.points[side].position] + path.points[side].spline!.points + [path.points[side+1].position]
                    for (t, p) in zip(BSpline.parameters(through), through) {
                        precondition(close(curve.evaluate(t).position, p), "No pasa por \(p)")
                    }
                }
            }
            let saved = attempt("guardar") { try JSONDecoder().decode(Path3D.self, from: JSONEncoder().encode(path)) }
            precondition(saved == path)
        }
    }
    let bad = #"{"points":[{"position":[0,0,0]},{"position":[0,0,0]}]}"#
    precondition((try? JSONDecoder().decode(Path3D.self, from: Data(bad.utf8))) == nil, "Se decodificó un lado nulo")

    // Editing.
    var path = straight
    attempt("añadir") { try path.insertPoint([100,50,0], at: 2) }
    attempt("dividir") { try path.insertPoint([50,0,0], at: 1) }
    attempt("mover") { try path.movePoint(1, to: [50,0,10]) }
    attempt("control") { try path.insertControl([75,5,20], side: 1, at: 0) }
    attempt("control 2") { try path.insertControl([90,2,10], side: 1, at: 1) }
    attempt("mover control") { try path.moveControl(side: 1, 0, to: [70,5,25]) }
    attempt("tangente") { try path.setTangent(1, true); try path.setTangent(2, true) }
    rejected("lado nulo", path) { try $0.movePoint(1, to: a) }
    rejected("control sobre un extremo", path) { try $0.moveControl(side: 1, 0, to: $0.points[1].position) }
    rejected("punto dentro de spline", path) { try $0.insertPoint([60,1,1], at: 2) }
    rejected("índice", path) { try $0.removePoint(4) }
    rejected("lado", path) { try $0.setSpline(3, nil) }
    rejected("control inexistente", path) { try $0.removeControl(side: 0, 0) }
    rejected("tangente en un extremo", path) { try $0.setTangent(0, true) }
    rejected("cúspide", attempt("cúspide base") { try Path3D(points: [
        Path3DPoint(position: a, spline: Path3DSpline(points: [[50,10,0]])),
        Path3DPoint(position: b, spline: Path3DSpline(points: [[50,10,0]])),
        Path3DPoint(position: [0,0,50])]) }) { try $0.setTangent(1, true) }
    // Removing a point joins the controls of both sides.
    var merged = path
    attempt("unir") { try merged.removePoint(2) }
    precondition(merged.points.count == 3 && merged.points[1].spline?.points.count == 2 && merged.points[1].tangent == true)
    attempt("quitar control") { try path.removeControl(side: 1, 1); try path.removeControl(side: 1, 0) }
    precondition(!path.hasSplines && path.points.allSatisfy { $0.tangent == nil }, "Quedaron marcas sin spline")
    attempt("quitar extremo") { try path.removePoint(3); try path.removePoint(0) }
    precondition(path.points.count == 2)
    rejected("menos de 2", path) { try $0.removePoint(0) }
    print("Path3D model checks passed.")
}
