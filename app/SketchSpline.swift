import Foundation
import OtriformEngine
import simd

// Splines (phase 28, task 28.17): the B-spline of a `SketchSpline`, its evaluation and what the editor does with it.
// A side is named by the vertex where it begins; its spline points are named by their place in `SketchSpline.points`.

typealias SplineCurve = BSpline<SIMD2<Double>>

/// A B-spline as the engine takes it (`FXSpline`, or `FXSpline3` in space): clamped, its first and last poles are the ends of the side.
/// The specializations matter: other files would otherwise run the generic code, many times slower.
struct BSpline<V: SIMD>: Equatable where V.Scalar == Double {
    var poles: [V]
    /// Increasing from 0 to 1, each with its multiplicity.
    var knots: [Double]
    var mults: [Int]
    var degree: Int

    /// `through` are both ends of the side and the spline points between them, two or more.
    /// An interpolated curve can also be given its derivative at either end, which adds one pole each.
    @_specialize(where V == SIMD2<Double>)
    @_specialize(where V == SIMD3<Double>)
    init(_ through: [V], interpolated: Bool, startDerivative: V? = nil, endDerivative: V? = nil) {
        let extra = interpolated ? [startDerivative, endDerivative].compactMap { $0 }.count : 0
        let n = through.count + extra, p = min(3, n-1)
        degree = p
        mults = [p+1] + [Int](repeating: 1, count: n-p-1) + [p+1]
        guard interpolated else {
            poles = through
            knots = (0...(n-p)).map { Double($0) / Double(n-p) }
            return
        }
        // Global interpolation with averaged knots (The NURBS Book, A9.1 and 9.2.2) over centripetal parameters.
        let t = Self.parameters(through)
        var sites = t // A derivative repeats its end.
        if startDerivative != nil { sites.insert(0, at: 0) }
        if endDerivative != nil { sites.append(1) }
        knots = [0] + (0..<(n-p-1)).map { j in sites[(j+1)...(j+p)].reduce(0,+) / Double(p) } + [1]
        let flat = Self.flat(knots, mults)
        var matrix = t.map { Self.basis($0, flat, p, n) }, right = through
        func derivative(_ value: V, pole: Int, span: Double, at row: Int) {
            var line = [Double](repeating: 0, count: n)
            line[pole] = -Double(p) / span
            line[pole+1] = Double(p) / span
            matrix.insert(line, at: row)
            right.insert(value, at: row)
        }
        if let value = endDerivative { derivative(value, pole: n-2, span: 1 - flat[n-1], at: matrix.count-1) }
        if let value = startDerivative { derivative(value, pole: 0, span: flat[p+1], at: 1) }
        // The collocation matrix is totally positive: elimination needs no pivoting.
        for i in 0..<n {
            for j in (i+1)..<n where matrix[j][i] != 0 {
                let factor = matrix[j][i] / matrix[i][i]
                for k in i..<n { matrix[j][k] -= factor * matrix[i][k] }
                right[j] -= right[i] * factor
            }
        }
        for i in (0..<n).reversed() {
            for k in (i+1)..<n { right[i] -= right[k] * matrix[i][k] }
            right[i] /= V(repeating: matrix[i][i])
        }
        poles = right
    }

    /// Where an interpolated curve passes through each of its points.
    @_specialize(where V == SIMD2<Double>)
    @_specialize(where V == SIMD3<Double>)
    static func parameters(_ points: [V]) -> [Double] {
        var t = [0.0]
        // The floor keeps points that meet during a solver step from dividing by zero.
        for i in 1..<points.count {
            let step = points[i] - points[i-1]
            t.append(t[i-1] + max((step * step).sum().squareRoot().squareRoot(), 1e-6))
        }
        return t.map { $0 / t[t.count-1] }
    }

    private static func flat(_ knots: [Double], _ mults: [Int]) -> [Double] {
        zip(knots, mults).flatMap { [Double](repeating: $0, count: $1) }
    }

    private static func span(_ t: Double, _ u: [Double], _ degree: Int, _ count: Int) -> Int {
        var k = degree
        while k < count-1 && t >= u[k+1] { k += 1 }
        return k
    }

    /// The value of every basis function at `t` (Cox-de Boor).
    private static func basis(_ t: Double, _ u: [Double], _ p: Int, _ count: Int) -> [Double] {
        let k = span(t, u, p, count)
        var n = [1.0]
        for d in stride(from: 1, through: p, by: 1) {
            var next = [Double](repeating: 0, count: d+1)
            for r in 0..<d {
                let i = k-d+1+r, part = n[r] / (u[i+d] - u[i])
                next[r] += (u[i+d] - t) * part
                next[r+1] += (t - u[i]) * part
            }
            n = next
        }
        var result = [Double](repeating: 0, count: count)
        for (r, value) in n.enumerated() { result[k-p+r] = value }
        return result
    }

    /// Position and first and second derivative at `t`, from 0 to 1.
    @_specialize(where V == SIMD2<Double>)
    @_specialize(where V == SIMD3<Double>)
    func evaluate(_ t: Double) -> (position: V, first: V, second: V) {
        var u = Self.flat(knots, mults), q = poles, p = degree, values: [V] = []
        let t = min(1, max(0, t))
        for _ in 0...2 {
            guard p >= 0, !q.isEmpty else { values.append(.zero); continue }
            let basis = Self.basis(t, u, p, q.count)
            values.append(zip(basis, q).reduce(V.zero) { $0 + $1.1 * $1.0 })
            // The derivative is a B-spline of one degree less.
            q = p == 0 ? [] : (0..<(q.count-1)).map { (q[$0+1] - q[$0]) * (Double(p) / (u[$0+p+1] - u[$0+1])) }
            u = Array(u.dropFirst().dropLast())
            p -= 1
        }
        return (values[0], values[1], values[2])
    }
}

extension BSpline where V == SIMD2<Double> {
    /// Signed curvature, positive turning counterclockwise.
    static func curvature(_ first: SIMD2<Double>, _ second: SIMD2<Double>) -> Double {
        let size = length(first)
        return size > 1e-12 ? (first.x*second.y - first.y*second.x) / (size*size*size) : 0
    }
}

/// A spline of a loop: it replaces the side that starts at point `side`.
struct SplineSide: Equatable {
    var side: Int
    var curve: SplineCurve
}

extension PolygonSketch {
    static let maxSplinePoints = 128 // In the whole sketch.

    var hasSplines: Bool { vertices.contains { $0.spline != nil } }

    func curve(side i: Int) -> SplineCurve? {
        vertices[i].spline.map {
            SplineCurve([vertices[i].position] + $0.points + [vertices[next(i)].position], interpolated: $0.interpolated)
        }
    }

    /// Position, unit tangent and signed curvature of any side, straight, arc or spline, at `t` from 0 to 1.
    func evaluate(side i: Int, at t: Double) -> (position: SIMD2<Double>, tangent: SIMD2<Double>, curvature: Double) {
        func unit(_ v: SIMD2<Double>) -> SIMD2<Double> { let size = length(v); return size > 1e-12 ? v/size : [1,0] }
        if let curve = curve(side: i) {
            let value = curve.evaluate(t)
            return (value.position, unit(value.first), SplineCurve.curvature(value.first, value.second))
        }
        let a = vertices[i].position, v = vector(i), sweep = (vertices[i].arcDegrees ?? 0) * .pi / 180
        guard abs(sweep) > 1e-10, length(v) > 1e-12 else { return (a + v*t, unit(v), 0) }
        let center = a + v/2 + SIMD2(-v.y, v.x) * (0.5 / tan(sweep/2))
        let from = a - center, turn = sweep * t
        let radial = SIMD2(from.x*cos(turn) - from.y*sin(turn), from.x*sin(turn) + from.y*cos(turn))
        let radius = length(from), way: Double = sweep < 0 ? -1 : 1
        return (center + radial, unit(SIMD2(-radial.y, radial.x)) * way, way / radius)
    }

    /// Points along a side, both ends included, for drawing and selecting only.
    func samples(side i: Int, count: Int = 64) -> [SIMD2<Double>] {
        if let curve = curve(side: i) { return (0...count).map { curve.evaluate(Double($0) / Double(count)).position } }
        return (0...count).map { evaluate(side: i, at: Double($0) / Double(count)).position }
    }

    /// The closest place of a side to `point`.
    func nearest(side i: Int, to point: SIMD2<Double>) -> (t: Double, distance: Double) {
        let curve = curve(side: i)
        func distance(_ t: Double) -> Double {
            length((curve?.evaluate(t).position ?? evaluate(side: i, at: t).position) - point)
        }
        var best = (0...128).map { Double($0) / 128 }.min { distance($0) < distance($1) }!
        var step = 1.0 / 128
        while step > 1e-9 {
            step /= 2
            best = [best, max(0, best-step), min(1, best+step)].min { distance($0) < distance($1) }!
        }
        return (best, distance(best))
    }

    // MARK: Editing. Every change is whole or not at all.

    /// What a document or an edit may say about its splines.
    func checkSplines() throws {
        var total = 0
        for i in vertices.indices {
            guard let spline = vertices[i].spline else { continue }
            let points = [vertices[i].position] + spline.points + [vertices[next(i)].position]
            total += spline.points.count
            guard hasSide(i), vertices[i].arcDegrees == nil, vertices[i].rule == .free, vertices[i].lockedLength == nil else {
                throw CADFailure.message("La spline de P\(i+1) no admite arco, reglas de segmento ni un extremo sin lado.")
            }
            guard spline.points.count >= (next(i) == i ? 2 : 1), total <= Self.maxSplinePoints else {
                throw CADFailure.message("Revisa los puntos de la spline de P\(i+1): máximo \(Self.maxSplinePoints) en el boceto.")
            }
            guard spline.points.allSatisfy({ abs($0.x) <= 10000 && abs($0.y) <= 10000 }) else {
                throw CADFailure.message("Coordenadas fuera de rango.")
            }
            guard zip(points, points.dropFirst()).allSatisfy({ length($1 - $0) >= 0.001 }) else {
                throw CADFailure.message("Separa los puntos coincidentes de la spline.")
            }
        }
    }

    private func requireSide(_ i: Int) throws {
        guard vertices.indices.contains(i), hasSide(i) else { throw CADFailure.message("Selecciona un segmento.") }
        guard !isProjected(vertex: i) else {
            throw CADFailure.message("La geometría proyectada es de solo lectura. Desvincúlala para editarla.")
        }
    }

    private func requireSpline(_ i: Int) throws -> SketchSpline {
        try requireSide(i)
        guard let spline = vertices[i].spline else { throw CADFailure.message("El lado no es una spline.") }
        return spline
    }

    private mutating func commit(_ candidate: PolygonSketch) throws {
        var candidate = candidate
        try candidate.checkSplines()
        try candidate.solveRelations()
        try candidate.checkSplines()
        self = candidate
    }

    /// Continuity written on side `i` that the new shape no longer has goes away.
    private mutating func dropBrokenContinuity(_ i: Int) {
        pruneConstraints()
        let id = vertices[i].id
        constraints = constraints?.filter { c in
            guard c.kind == .smooth || c.kind == .curvature, c.refs.contains(where: { $0 == id }) else { return true }
            var alone = self
            alone.constraints = [c]
            return (try? alone.checkConstraintsHold()) != nil
        }
        if constraints?.isEmpty == true { constraints = nil }
    }

    /// Turns a straight or arc side into a spline with its shape: exactly for a straight one, through two of its points for
    /// an arc. The segment rules and the constraints that need a straight side or an arc go away.
    mutating func makeSpline(_ i: Int, interpolated: Bool = true, points: [SIMD2<Double>]? = nil) throws {
        try requireSide(i)
        guard vertices[i].spline == nil else { throw CADFailure.message("El lado ya es una spline.") }
        var result = self
        let points = points ?? [1.0/3, 2.0/3].map { evaluate(side: i, at: $0).position }
        // Rules that copy this side, or are tangent to it.
        for j in vertices.indices where vertices[j].rule.relative {
            let reference = vertices[j].rule == .tangent ? previous(j) : vertices[j].reference ?? previous(j)
            if reference == i { result.vertices[j].rule = .free; result.vertices[j].reference = nil }
        }
        result.vertices[i].rule = .free
        result.vertices[i].reference = nil
        result.vertices[i].lockedLength = nil
        result.vertices[i].arcDegrees = nil
        result.vertices[i].spline = SketchSpline(interpolated: interpolated, points: points)
        result.dropBrokenContinuity(i)
        try commit(result)
    }

    /// Back to a straight side.
    mutating func removeSpline(_ i: Int) throws {
        _ = try requireSpline(i)
        var result = self
        result.vertices[i].spline = nil
        let r = contourRange(i)
        if vertices[i].construction != true && !(isPath && vertices[i].contour == nil)
            && r.count < 3 && !(r.count == 2 && r.contains { result.vertices[$0].spline != nil }) {
            throw CADFailure.message("El contorno quedaría sin área. Añade vértices o elimina el contorno.")
        }
        result.dropBrokenContinuity(i)
        try commit(result)
    }

    /// A new spline from clicks: closed, one vertex that it leaves and returns to; open, an auxiliary curve.
    /// Returns the name of its side.
    @discardableResult
    mutating func addSpline(_ positions: [SIMD2<Double>], closed: Bool, interpolated: Bool = true) throws -> UUID {
        guard positions.count >= 3 else { throw CADFailure.message("La spline necesita al menos 3 puntos.") }
        var result = self
        let contour = try result.addContour(closed ? [positions[0]] : [positions[0], positions[positions.count-1]],
                                            construction: !closed)
        let i = result.vertices.indices.first { result.contourID($0) == contour }!
        guard result.vertices[i].spline == nil, closed ? result.contourRange(i).count == 1 : true else {
            throw CADFailure.message("El contorno principal ya existe.")
        }
        result.vertices[i].spline = SketchSpline(interpolated: interpolated,
                                                 points: Array(positions.dropFirst().dropLast(closed ? 0 : 1)))
        try commit(result)
        return vertices[i].id!
    }

    /// Adds a point to the spline of side `i` next to `position` and returns its place. An interpolated spline
    /// passes through it; a control point goes into the closest stretch of the control polygon.
    @discardableResult
    mutating func insertSplinePoint(_ i: Int, at position: SIMD2<Double>) throws -> Int {
        var spline = try requireSpline(i)
        let through = [vertices[i].position] + spline.points + [vertices[next(i)].position]
        let k: Int
        if spline.interpolated {
            let t = nearest(side: i, to: position).t
            k = min(spline.points.count, SplineCurve.parameters(through).dropFirst().filter { $0 < t }.count)
        } else {
            func gap(_ k: Int) -> Double {
                let a = through[k], v = through[k+1] - a
                return length(position - a - v * min(1, max(0, dot(position - a, v) / max(dot(v, v), 1e-12))))
            }
            k = (0..<(through.count-1)).min { gap($0) < gap($1) }!
        }
        spline.points.insert(position, at: k)
        var result = self
        result.vertices[i].spline = spline
        try commit(result)
        return k
    }

    /// With constraints, `position` is a goal that yields to them, as when a vertex is dragged.
    mutating func moveSplinePoint(_ i: Int, _ k: Int, to position: SIMD2<Double>) throws {
        var spline = try requireSpline(i)
        guard spline.points.indices.contains(k) else { throw CADFailure.message("El punto de la spline no existe.") }
        var result = self
        if constraints?.isEmpty == false {
            try result.resolve(drag: (variable: splineVariable(i) + 2*k, to: position))
        } else {
            spline.points[k] = position
            result.vertices[i].spline = spline
        }
        try result.checkSplines()
        self = result
    }

    /// The last point takes the spline with it and leaves a straight side.
    mutating func removeSplinePoint(_ i: Int, _ k: Int) throws {
        var spline = try requireSpline(i)
        guard spline.points.indices.contains(k) else { throw CADFailure.message("El punto de la spline no existe.") }
        guard spline.points.count > 1 else { return try removeSpline(i) }
        spline.points.remove(at: k)
        var result = self
        result.vertices[i].spline = spline
        try commit(result)
    }

    // MARK: Engine

    /// The path with its splines, for `fx_validate_curve_path` and `fx_sweep_curve`.
    var pathSplines: [SplineSide] { splines(in: vertices.indices.filter { vertices[$0].contour == nil && vertices[$0].construction != true }) }

    func splines<S: Sequence<Int>>(in contour: S) -> [SplineSide] {
        contour.enumerated().compactMap { k, i in curve(side: i).map { SplineSide(side: k, curve: $0) } }
    }

    /// Calls `body` with the loops as the engine takes them; the pointers live only during the call.
    static func withEngineLoops<T>(_ points: [[FXPoint]], _ splines: [[SplineSide]], _ body: ([FXLoop]) throws -> T) rethrows -> T {
        var release: [() -> Void] = []
        defer { release.forEach { $0() } }
        func keep<E>(_ list: [E]) -> UnsafePointer<E> {
            let buffer = UnsafeMutableBufferPointer<E>.allocate(capacity: list.count)
            _ = buffer.initialize(from: list)
            release.append { buffer.deallocate() } // Plain C values: nothing to deinitialize.
            return UnsafePointer(buffer.baseAddress!)
        }
        let loops = points.indices.map { n in
            let own = splines.indices.contains(n) ? splines[n] : []
            let spans = own.map { s in
                FXSpline(side: s.side, poles: keep(s.curve.poles.map { FXPoint(u: $0.x, v: $0.y, bulge: 0) }),
                         poleCount: s.curve.poles.count, knots: keep(s.curve.knots), mults: keep(s.curve.mults.map(Int32.init)),
                         knotCount: s.curve.knots.count, degree: Int32(s.curve.degree))
            }
            return FXLoop(points: keep(points[n]), count: points[n].count,
                          splines: spans.isEmpty ? nil : keep(spans), splineCount: spans.count)
        }
        return try body(loops)
    }
}
