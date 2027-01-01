import Foundation
import simd

// Local diagnosis: the Jacobian rank belongs to one position. Where segments align, the count
// may exceed the real mobility and a search from nearby positions may miss a distant solution.
struct SketchDiagnosis: Equatable {
    var freedom: Int?         // Nil if the rules are incompatible or the search did not converge.
    var dependent: [Int] = [] // Segment indices of the rules written on the vertices, as in `conflicting`.
    var conflicting: [Int] = []
    var outside: [Int] = []   // Always empty since every rule is solved. Kept by the contract.
    var redundant: [UUID] = []    // Constraint names.
    var incompatible: [UUID] = []
    var converged = true

    func lines(for sketch: PolygonSketch) -> [String] {
        func names(_ segments: [Int], _ constraints: [UUID]) -> String {
            (segments.map(sketch.segmentName) + constraints.compactMap { id in
                sketch.constraints?.first { $0.id == id }?.kind.title
            }).joined(separator: ", ")
        }
        var lines: [String] = []
        if let freedom {
            lines.append("\(freedom) \(freedom == 1 ? "grado" : "grados") de libertad.")
        } else if converged {
            let list = names(conflicting, incompatible)
            lines.append("Reglas incompatibles\(list.isEmpty ? "" : " en \(list)"). Libera una.")
        } else { lines.append("El cálculo de las restricciones no convergió.") }
        if !dependent.isEmpty || !redundant.isEmpty {
            lines.append("Reglas dependientes en \(names(dependent, redundant)). Alguna sobra.")
        }
        return lines
    }
}

extension SketchConstraint.Kind {
    var title: String {
        switch self {
        case .coincident: "Coincidencia"
        case .horizontal: "Horizontal"
        case .vertical: "Vertical"
        case .parallel: "Paralelismo"
        case .perpendicular: "Perpendicularidad"
        case .tangent: "Tangencia"
        case .equal: "Igualdad"
        case .concentric: "Concentricidad"
        case .symmetric: "Simetría"
        case .distance: "Distancia"
        case .angle: "Ángulo"
        case .radius: "Radio"
        case .diameter: "Diámetro"
        case .fixed: "Punto fijo"
        case .rigid: "Rigidez"
        case .smooth: "Continuidad tangente (G1)"
        case .curvature: "Continuidad de curvatura (G2)"
        }
    }
}

// One scalar equation and the variables it reads.
private struct Row {
    var segment: Int?
    var constraint: UUID?
    let variables: [Int]
    let residual: ([Double]) -> Double
}

private func point(_ q: [Double], _ i: Int) -> SIMD2<Double> { SIMD2(q[i],q[i+1]) }
private func unit(_ v: SIMD2<Double>) -> SIMD2<Double> { let size = length(v); return size > 1e-12 ? v/size : [1,0] }
private func cross2(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { a.x*b.y-a.y*b.x }
/// Signed angle left between `a` turned by `angle` radians and `b`.
private func turn(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ angle: Double) -> Double {
    let u = unit(a), t = SIMD2(u.x*cos(angle)-u.y*sin(angle), u.x*sin(angle)+u.y*cos(angle)), v = unit(b)
    return atan2(cross2(t,v),dot(t,v))
}

// Variables: u, v of every vertex, then u, v, radius of every opening and then u, v of every spline point,
// centered and scaled to unit size, so the tolerances do not depend on the sketch.
private struct System {
    var center = SIMD2<Double>.zero
    var scale = 1.0
    var start: [Double] = []
    var rows: [Row] = []
}

extension PolygonSketch {
    func segmentName(_ i: Int) -> String { "P\(i+1) → P\(next(i)+1)" }
    private var segments: [Int] { vertices.indices.filter(hasSide) }
    private func arc(_ i: Int) -> Double { (vertices[i].arcDegrees ?? 0) * .pi/180 }
    private func vertex(_ id: UUID) -> Int? { vertices.firstIndex { $0.id == id } }
    private func hole(_ id: UUID) -> Int? {
        openingIDs?.firstIndex(of: id).flatMap { $0 < openings.count ? $0 : nil }
    }

    /// Where the spline points of side `i` begin among the variables.
    func splineVariable(_ i: Int) -> Int {
        2*vertices.count + 3*openings.count + 2*vertices[..<i].reduce(0) { $0 + ($1.spline?.points.count ?? 0) }
    }

    /// Travel direction and signed curvature where side `i` begins or ends.
    private func sideEnd(_ i: Int, atEnd: Bool) -> (variables: [Int], value: ([Double]) -> (direction: SIMD2<Double>, curvature: Double)) {
        let a = 2*i, b = 2*next(i)
        if let spline = vertices[i].spline {
            let first = splineVariable(i)
            let through = [a] + spline.points.indices.map { first + 2*$0 } + [b]
            return (through.flatMap { [$0,$0+1] }, { q in
                let curve = SplineCurve(through.map { point(q,$0) }, interpolated: spline.interpolated)
                let value = curve.evaluate(atEnd ? 1 : 0)
                return (value.first, SplineCurve.curvature(value.first, value.second))
            })
        }
        let sweep = arc(i), angle = atEnd ? sweep/2 : -sweep/2
        return ([a,a+1,b,b+1], { q in
            let v = point(q,b) - point(q,a)
            return (SIMD2(v.x*cos(angle)-v.y*sin(angle), v.x*sin(angle)+v.y*cos(angle)), 2*sin(sweep/2) / max(length(v), 1e-12))
        })
    }

    /// Throws if the constraint names something that does not exist or cannot take that rule.
    private func rows(for c: SketchConstraint, in s: System) throws -> [Row] {
        let invalid = CADFailure.message("\(c.kind.title): la restricción apunta a una geometría que no existe o no es válida.")
        let count = switch c.kind {
        case .symmetric: 3
        case .radius, .diameter, .fixed, .rigid: 1
        default: 2
        }
        // The axis of a symmetry may start at one of its points.
        // Continuity of a spline with itself, where it returns to its only vertex, names that side twice.
        let continuity = c.kind == .smooth || c.kind == .curvature
        let distinct = c.kind == .symmetric ? Array(c.refs.prefix(2)) : continuity ? [] : c.refs
        guard c.refs.count == count, Set(distinct).count == distinct.count else { throw invalid }
        let base = 2*vertices.count, start = s.start, value = c.value ?? 0
        func make(_ variables: [Int], _ residual: @escaping ([Double]) -> Double) -> Row {
            Row(constraint: c.id, variables: variables, residual: residual)
        }
        // A point is a vertex or the center of an opening.
        func at(_ k: Int) throws -> Int {
            if let i = vertex(c.refs[k]) { return 2*i }
            if let h = hole(c.refs[k]) { return base+3*h }
            throw invalid
        }
        func side(_ k: Int) throws -> (index: Int, variables: [Int], vector: ([Double]) -> SIMD2<Double>) {
            // Only continuity takes a spline: the chord of one says nothing about the curve.
            guard let i = vertex(c.refs[k]), hasSide(i), vertices[i].spline == nil else { throw invalid }
            let a = 2*i, b = 2*next(i)
            return (i, [a,a+1,b,b+1], { point($0,b)-point($0,a) })
        }
        // An opening, or the circle an arc belongs to.
        func circle(_ k: Int) throws -> (variables: [Int], center: ([Double]) -> SIMD2<Double>, radius: ([Double]) -> Double) {
            if let h = hole(c.refs[k]) {
                let a = base+3*h
                return ([a,a+1,a+2], { point($0,a) }, { $0[a+2] })
            }
            let line = try side(k)
            let angle = arc(line.index), a = 2*line.index, d = line.vector
            guard abs(angle) > 1e-10 else { throw invalid }
            return (line.variables, { q in
                let v = d(q)
                return point(q,a) + v/2 + SIMD2(-v.y,v.x) * (0.5/tan(angle/2))
            }, { length(d($0)) / (2*abs(sin(angle/2))) })
        }
        func axes(_ a: Int, _ b: Int) -> [Row] {
            [0,1].map { k in make([a+k,b+k]) { $0[a+k]-$0[b+k] } }
        }
        switch c.kind {
        case .coincident: return axes(try at(0), try at(1))
        case .horizontal, .vertical:
            let k = c.kind == .horizontal ? 1 : 0, a = try at(0)+k, b = try at(1)+k
            return [make([a,b]) { $0[b]-$0[a] }]
        case .parallel, .perpendicular:
            let a = try side(0), b = try side(1), parallel = c.kind == .parallel
            return [make(a.variables+b.variables) { q in
                let u = unit(a.vector(q)), v = unit(b.vector(q))
                return parallel ? cross2(u,v) : dot(u,v)
            }]
        case .tangent:
            let a = try side(0)
            if hole(c.refs[1]) == nil {
                let b = try side(1)
                let first: (Int,Int)
                if b.index == next(a.index) { first = (a.index,b.index) }
                else if a.index == next(b.index) { first = (b.index,a.index) }
                else { throw CADFailure.message("La tangencia requiere dos segmentos consecutivos o un segmento y un círculo.") }
                let (u,v) = first.0 == a.index ? (a,b) : (b,a)
                let angle = (arc(first.0)+arc(first.1))/2
                return [make(u.variables+v.variables) { turn(u.vector($0),v.vector($0),angle) }]
            }
            let round = try circle(1), p = 2*a.index, d = a.vector
            if abs(arc(a.index)) > 1e-10 {
                let own = try circle(0)
                let gap: ([Double]) -> Double = { length(own.center($0)-round.center($0)) }
                // Outside, or one inside the other: whichever is closest now.
                let pairs: [(Double,Double)] = [(1,1),(1,-1),(-1,1)]
                let (x,y) = pairs.min { l, r in
                    abs(gap(start) - l.0*own.radius(start) - l.1*round.radius(start))
                        < abs(gap(start) - r.0*own.radius(start) - r.1*round.radius(start))
                }!
                return [make(own.variables+round.variables) { gap($0) - x*own.radius($0) - y*round.radius($0) }]
            }
            let offset: ([Double]) -> Double = { cross2(unit(d($0)), round.center($0)-point($0,p)) }
            let sign: Double = offset(start) < 0 ? -1 : 1
            return [make(a.variables+round.variables) { offset($0) - sign*round.radius($0) }]
        case .equal:
            if c.refs.contains(where: { hole($0) != nil }) {
                let a = try circle(0), b = try circle(1)
                return [make(a.variables+b.variables) { a.radius($0)-b.radius($0) }]
            }
            let a = try side(0), b = try side(1)
            return [make(a.variables+b.variables) { length(a.vector($0))-length(b.vector($0)) }]
        case .concentric:
            let a = try circle(0), b = try circle(1)
            return [0,1].map { k in make(a.variables+b.variables) { a.center($0)[k]-b.center($0)[k] } }
        case .symmetric:
            let a = try at(0), b = try at(1), axis = try side(2), o = 2*axis.index
            let variables = [a,a+1,b,b+1] + axis.variables
            return [make(variables) { q in cross2(unit(axis.vector(q)), (point(q,a)+point(q,b))/2 - point(q,o)) },
                    make(variables) { q in dot(unit(axis.vector(q)), point(q,b)-point(q,a)) }]
        case .distance:
            let a = try at(0), b = try at(1), target = value/s.scale
            return [make([a,a+1,b,b+1]) { length(point($0,b)-point($0,a)) - target }]
        case .angle:
            let a = try side(0), b = try side(1)
            return [make(a.variables+b.variables) { turn(a.vector($0),b.vector($0),value * .pi/180) }]
        case .radius, .diameter:
            let a = try circle(0), target = value/s.scale / (c.kind == .diameter ? 2 : 1)
            return [make(a.variables) { a.radius($0)-target }]
        case .fixed:
            let variables: [Int]
            if let h = hole(c.refs[0]) { variables = [0,1,2].map { base+3*h+$0 } }
            else { let a = try at(0); variables = [a,a+1] }
            return variables.map { k in make([k]) { $0[k]-start[k] } }
        case .rigid:
            let a = try side(0), d = a.vector(start)
            return [0,1].map { k in make(a.variables) { a.vector($0)[k]-d[k] } }
        case .smooth, .curvature:
            guard let i = vertex(c.refs[0]), let j = vertex(c.refs[1]), hasSide(i), hasSide(j) else { throw invalid }
            guard next(i) == j || next(j) == i else {
                throw CADFailure.message("\(c.kind.title): requiere dos lados consecutivos.")
            }
            let (from, to) = next(i) == j ? (i,j) : (j,i)
            let a = sideEnd(from, atEnd: true), b = sideEnd(to, atEnd: false)
            let direction = make(a.variables+b.variables) { turn(a.value($0).direction, b.value($0).direction, 0) }
            guard c.kind == .curvature else { return [direction] }
            // A straight side and an arc keep their curvature whatever moves: they never meet in G2.
            if vertices[from].spline == nil && vertices[to].spline == nil && (abs(arc(from)) > 1e-10) != (abs(arc(to)) > 1e-10) {
                throw CADFailure.message("\(c.kind.title): una recta y un arco no pueden tener la misma curvatura.")
            }
            // The arctangent keeps tight bends from outweighing every other rule.
            return [direction, make(a.variables+b.variables) { atan(a.value($0).curvature) - atan(b.value($0).curvature) }]
        }
    }

    /// The segment a relative rule copies, which `constrainedVector` has already checked.
    private func referenceSegment(_ i: Int) -> Int {
        let previous = previous(i)
        return vertices[i].rule == .tangent ? previous : (vertices[i].reference ?? previous)
    }

    /// Every rule of the sketch: the ones written on the vertices and the constraints.
    private func system() throws -> System {
        for i in vertices.indices where vertices[i].rule.relative || vertices[i].lockedLength != nil {
            _ = try constrainedVector(i)
        }
        var s = System()
        let holes = openings, list = constraints ?? []
        let splinePoints = vertices.flatMap { $0.spline?.points ?? [] }
        let centers: [SIMD2<Double>] = vertices.map(\.position) + holes.map { SIMD2($0.x,$0.y) } + splinePoints
        if !centers.isEmpty { s.center = centers.reduce(.zero,+) / Double(centers.count) }
        var sizes = centers.map { length($0-s.center) } + holes.map(\.z) + vertices.compactMap(\.lockedLength)
        for c in list {
            switch c.kind {
            case .distance, .radius, .diameter:
                guard let value = c.value, (0.001...30000).contains(value) else {
                    throw CADFailure.message("\(c.kind.title): escribe una medida entre 0,001 y 30000 mm.")
                }
                sizes.append(value)
            case .angle:
                guard let value = c.value, (-180...180).contains(value) else {
                    throw CADFailure.message("El ángulo admite de −180° a 180°.")
                }
            default: break
            }
        }
        if let size = sizes.max(), size > 0 { s.scale = size }
        func scaled(_ p: SIMD2<Double>) -> [Double] { [(p.x-s.center.x)/s.scale, (p.y-s.center.y)/s.scale] }
        s.start = vertices.flatMap { scaled($0.position) }
        s.start += holes.flatMap { scaled(SIMD2($0.x,$0.y)) + [$0.z/s.scale] }
        s.start += splinePoints.flatMap(scaled)
        let start = s.start
        for i in vertices.indices where vertices[i].fixed == true {
            for k in [2*i,2*i+1] { s.rows.append(Row(variables: [k]) { $0[k]-start[k] }) }
        }
        for i in segments {
            let a = 2*i, b = 2*next(i), rule = vertices[i].rule
            let d: ([Double]) -> SIMD2<Double> = { point($0,b)-point($0,a) }
            func add(_ extra: [Int] = [], _ residual: @escaping ([Double]) -> Double) {
                s.rows.append(Row(segment: i, variables: [a,a+1,b,b+1]+extra, residual: residual))
            }
            if rule == .horizontal { add { d($0).y } }
            if rule == .vertical { add { d($0).x } }
            if rule == .rigid {
                let held = d(start)
                add { d($0).x-held.x }
                add { d($0).y-held.y }
            }
            if let locked = vertices[i].lockedLength {
                let target = locked/s.scale
                add { length(d($0))-target }
            }
            guard rule.relative else { continue }
            let r = referenceSegment(i), x = 2*r, y = 2*next(r)
            let other: ([Double]) -> SIMD2<Double> = { point($0,y)-point($0,x) }
            let variables = [x,x+1,y,y+1]
            switch rule {
            case .parallel: add(variables) { cross2(unit(other($0)),unit(d($0))) }
            case .perpendicular: add(variables) { dot(unit(other($0)),unit(d($0))) }
            case .equal: add(variables) { length(d($0))-length(other($0)) }
            default:
                let angle = (arc(r)+arc(i))/2
                add(variables) { turn(other($0),d($0),angle) }
            }
        }
        for c in list { s.rows += try rows(for: c, in: s) }
        return s
    }

    /// Variables of projected geometry, which no rule may move.
    private var locked: Set<Int> {
        let owned = readOnlyIDs
        guard !owned.isEmpty else { return [] }
        var result: Set<Int> = []
        for (i, vertex) in vertices.enumerated() where vertex.id.map(owned.contains) == true { result.formUnion([2*i, 2*i+1]) }
        for (h, id) in (openingIDs ?? []).enumerated() where owned.contains(id) {
            result.formUnion((0..<3).map { 2*vertices.count + 3*h + $0 })
        }
        return result
    }

    // Central differences: every row reads a handful of variables.
    private func jacobian(_ rows: [Row], at q: [Double]) -> [[(Int,Double)]] {
        var probe = q
        return rows.map { row in
            Set(row.variables).map { i in
                let h = 1e-6
                probe[i] = q[i]+h
                var delta = row.residual(probe)
                probe[i] = q[i]-h
                delta -= row.residual(probe)
                probe[i] = q[i]
                if abs(delta) > 3 { delta -= delta < 0 ? -2 * .pi : 2 * .pi } // An angle crossed ±180°.
                return (i, delta/(2*h))
            }
        }
    }

    private typealias Fit = (q: [Double], residuals: [Double], stalled: Bool)

    private func error(_ residuals: [Double]) -> Double { residuals.reduce(0) { $0 + $1*$1 } }
    private func solved(_ residuals: [Double]) -> Bool { residuals.allSatisfy { abs($0) < 1e-9 } }

    // Levenberg-Marquardt. The damping also handles the free directions.
    private func settle(_ start: [Double], _ rows: [Row], frozen: Set<Int> = []) -> Fit {
        let n = start.count
        var q = start, current = rows.map { $0.residual(start) }, damping = 1e-3, gain = 0.0, iterations = 0
        while iterations < 100, damping < 1e8, current.contains(where: { abs($0) > 1e-13 }) {
            iterations += 1
            var matrix = [Double](repeating: 0,count: n*n), step = [Double](repeating: 0,count: n)
            for (all,residual) in zip(jacobian(rows, at: q),current) {
                let terms = all.filter { !frozen.contains($0.0) }
                for (i,x) in terms {
                    step[i] -= x*residual
                    for (j,y) in terms { matrix[i*n+j] += x*y }
                }
            }
            guard step.contains(where: { abs($0) > 1e-13 }) else { break }
            for i in 0..<n { matrix[i*n+i] += damping }
            for i in 0..<n {
                for j in (i+1)..<max(n,i+1) where matrix[j*n+i] != 0 {
                    let factor = matrix[j*n+i]/matrix[i*n+i]
                    for k in i..<n { matrix[j*n+k] -= factor*matrix[i*n+k] }
                    step[j] -= factor*step[i]
                }
            }
            for i in (0..<n).reversed() {
                for k in (i+1)..<max(n,i+1) { step[i] -= matrix[i*n+k]*step[k] }
                step[i] /= matrix[i*n+i]
            }
            let trial = zip(q,step).map(+), next = rows.map { $0.residual(trial) }
            if error(next) < error(current) {
                gain = 1 - error(next)/error(current)
                q = trial
                current = next
                damping = max(damping/10,1e-10)
            } else { damping *= 10 }
        }
        // shortcut: still improving by more than 1% after 100 steps counts as not converged, not as incompatible.
        return (q, current, iterations < 100 || gain < 0.01)
    }

    // Aligned points can hide a solution, so retry from slightly displaced positions.
    private func search(_ start: [Double], _ rows: [Row], frozen: Set<Int>) -> Fit {
        var best = settle(start, rows, frozen: frozen)
        for attempt in 1...3 where !solved(best.residuals) {
            let moved = start.enumerated().map { frozen.contains($0) ? $1 : $1 + 0.1*sin(Double($0+1)*12.9898*Double(attempt)) }
            let other = settle(moved, rows, frozen: frozen)
            if error(other.residuals) < error(best.residuals) { best = other }
        }
        return best
    }

    func diagnose() -> SketchDiagnosis {
        let system: System
        do { system = try self.system() }
        catch {
            let broken = (constraints ?? []).filter { (try? rows(for: $0, in: System(start: unscaled))) == nil }
            return SketchDiagnosis(freedom: nil, incompatible: broken.map(\.id))
        }
        let n = system.start.count, rows = system.rows
        guard n > 0 else { return SketchDiagnosis(freedom: 0) }
        let locked = self.locked
        let best = search(system.start, rows, frozen: locked)
        guard solved(best.residuals) else {
            guard best.stalled else { return SketchDiagnosis(freedom: nil, converged: false) }
            // At the least-squares minimum only the rules pulling against each other keep a residual.
            let limit = 1e-3 * (best.residuals.map(abs).max() ?? 0)
            let against = zip(rows,best.residuals).filter { abs($0.1) > limit }.map(\.0)
            return SketchDiagnosis(freedom: nil, conflicting: Set(against.compactMap(\.segment)).sorted(),
                                   incompatible: named(against))
        }

        // A rule between projected geometry only has nothing to move: it holds, and it does not count as spare.
        let free = rows.filter { !$0.variables.allSatisfy(locked.contains) }
        let terms = jacobian(free, at: best.q).map { $0.filter { !locked.contains($0.0) } }
        let (rank, dependent) = rankOfRules(terms, variables: n)
        let spare = dependent.sorted().map { free[$0] }
        return SketchDiagnosis(freedom: n-locked.count-rank, dependent: Set(spare.compactMap(\.segment)).sorted(),
                               redundant: named(spare))
    }

    // Gram-Schmidt with column pivoting over the gradients of the rules. Taking the most independent one
    // first keeps the noise of the derivatives from passing for rank in large, nearly flat profiles.
    // The rules left over, and the ones they are a combination of, are the dependent ones.
    private func rankOfRules(_ terms: [[(Int,Double)]], variables n: Int) -> (rank: Int, dependent: Set<Int>) {
        let m = terms.count
        var columns = terms.map { list in
            var column = [Double](repeating: 0,count: n)
            for (i,x) in list { column[i] = x }
            return column
        }
        func norm(_ v: [Double]) -> Double { sqrt(v.reduce(0) { $0 + $1*$1 }) }
        var factors = [[Double]](repeating: [],count: m) // Of each rule, on the basis chosen so far.
        var left = Array(0..<m), pivots: [Int] = [], basis: [[Double]] = []
        while basis.count < n {
            var k = 0, size = 0.0
            for (i,column) in left.enumerated() { let s = norm(columns[column]); if s > size { (k,size) = (i,s) } }
            guard size > 1e-7 else { break }
            let pivot = left.remove(at: k)
            var q = columns[pivot]
            for axis in basis { // Once more against the basis: rounding leaves a trace of it.
                let x = zip(axis,q).reduce(0) { $0 + $1.0*$1.1 }
                for i in 0..<n { q[i] -= x*axis[i] }
            }
            let length = norm(q)
            for i in 0..<n { q[i] /= length }
            factors[pivot].append(length)
            for column in left {
                var x = 0.0
                for i in 0..<n { x += q[i]*columns[column][i] }
                for i in 0..<n { columns[column][i] -= x*q[i] }
                factors[column].append(x)
            }
            basis.append(q)
            pivots.append(pivot)
        }
        var dependent = Set(left)
        for column in left {
            var x = factors[column]
            for i in x.indices.reversed() {
                for j in (i+1)..<x.count { x[i] -= factors[pivots[j]][i]*x[j] }
                x[i] /= factors[pivots[i]][i]
                if abs(x[i]) > 1e-6 { dependent.insert(pivots[i]) }
            }
        }
        return (pivots.count, dependent)
    }

    private func named(_ rows: [Row]) -> [UUID] {
        let ids = Set(rows.compactMap(\.constraint))
        return (constraints ?? []).map(\.id).filter(ids.contains)
    }

    // Only for checking names: the values do not matter, the count of variables does.
    private var unscaled: [Double] { [Double](repeating: 0,count: splineVariable(vertices.count)) }

    /// Drops the constraints whose geometry is gone. `points` are vertices that stopped being the same point,
    /// and `sides` the ones whose side stopped being the same side.
    mutating func pruneConstraints(lostPoints points: Set<UUID> = [], lostSides sides: Set<UUID> = []) {
        guard let list = constraints else { return }
        let probe = System(start: unscaled)
        let kept = list.filter { c in
            let used: ArraySlice<UUID> = switch c.kind {
            case .coincident, .horizontal, .vertical, .distance, .symmetric: c.refs.prefix(2)
            case .fixed: c.refs.prefix(1)
            default: []
            }
            return points.isDisjoint(with: used) && sides.isDisjoint(with: c.refs.dropFirst(used.count))
                && (try? rows(for: c, in: probe)) != nil
        }
        constraints = kept.isEmpty ? nil : kept
    }

    /// Checks the constraints as they stand, without moving anything.
    func checkConstraintsHold() throws {
        guard constraints?.isEmpty == false else { return }
        let system = try system()
        guard system.rows.allSatisfy({ $0.constraint == nil || abs($0.residual(system.start)) < 1e-7 }) else {
            throw CADFailure.message("Una restricción del boceto no se cumple.")
        }
    }

    // Iterate on a copy. A conflicting cycle must not leave a half-adjusted profile.
    mutating func solveRelations() throws { try resolve() }

    /// `drag` asks a point, given by its first variable (`2*vertex` or a spline point), to go to a position: a temporary
    /// goal that yields to every rule.
    mutating func resolve(drag: (variable: Int, to: SIMD2<Double>)? = nil) throws {
        let system = try system(), rows = system.rows
        var from = system.start
        if let drag {
            for k in 0...1 { from[drag.variable+k] = (drag.to[k]-system.center[k])/system.scale }
        } else if solved(rows.map { $0.residual(from) }) { return }

        // Preferences, dropped one by one: the dragged point stays where asked, and the segments
        // that others copy stay where they are.
        let locked = self.locked
        let wanted = drag.map { [$0.variable, $0.variable+1] } ?? []
        var held: Set<Int> = []
        for i in segments where vertices[i].rule.relative {
            let r = referenceSegment(i)
            for j in [r,next(r)] where 2*j != drag?.variable { held.formUnion([2*j,2*j+1]) }
        }
        var best: Fit?
        for list in [wanted+held.sorted(), wanted] where !list.isEmpty {
            let fit = settle(from, rows, frozen: locked.union(list))
            if solved(fit.residuals) { best = fit; break }
        }
        // Out of reach: a weak pull finds the closest place the rules allow, and then they alone are met.
        if best == nil, !wanted.isEmpty {
            let pull = wanted.map { k in
                let goal = from[k]
                return Row(variables: [k]) { ($0[k]-goal) * 1e-3 }
            }
            let fit = settle(settle(from, rows+pull, frozen: locked).q, rows, frozen: locked)
            if solved(fit.residuals) { best = fit }
        }
        let fit = best ?? search(from, rows, frozen: locked)
        guard solved(fit.residuals) else {
            throw CADFailure.message(fit.stalled
                ? "No se pudieron cumplir todas las restricciones a la vez. Libera alguna."
                : "El cálculo de las restricciones no convergió. Se conserva el último estado válido.")
        }

        func value(_ k: Int, _ axis: Int?, _ old: Double) -> Double {
            let new = fit.q[k]*system.scale + (axis.map { system.center[$0] } ?? 0)
            // Rounding noise must not move a geometry that was already right.
            return abs(new-old) < 1e-8 ? old : (new*1e9).rounded()/1e9
        }
        var candidate = self
        for i in vertices.indices {
            for k in 0...1 { candidate.vertices[i].position[k] = value(2*i+k, k, vertices[i].position[k]) }
        }
        var offset = 2*vertices.count + 3*openings.count
        for i in vertices.indices {
            guard var spline = vertices[i].spline else { continue }
            for k in spline.points.indices {
                for axis in 0...1 { spline.points[k][axis] = value(offset+axis, axis, spline.points[k][axis]) }
                offset += 2
            }
            candidate.vertices[i].spline = spline
        }
        let base = 2*vertices.count
        candidate.place(openings.enumerated().map { h, old in
            SIMD3(value(base+3*h,0,old.x), value(base+3*h+1,1,old.y), value(base+3*h+2,nil,old.z))
        })
        guard candidate.vertices.allSatisfy({ abs($0.position.x) <= 10000 && abs($0.position.y) <= 10000 }),
              candidate.openings.allSatisfy({ abs($0.x) <= 10000 && abs($0.y) <= 10000 }) else {
            throw CADFailure.message("Coordenadas fuera de rango.")
        }
        guard candidate.openings.allSatisfy({ (0.001...10000).contains($0.z) }) else {
            throw CADFailure.message("Radio del hueco fuera de rango.")
        }
        guard segments.allSatisfy({ length(candidate.vector($0)) >= 0.001 || length(vector($0)) < 0.001 }) else {
            throw CADFailure.message("Las restricciones reducirían un segmento a cero. Libera alguna.")
        }
        // A handle collapsed onto its vertex has no direction: continuity would hold only by name.
        for c in constraints ?? [] where c.kind == .smooth || c.kind == .curvature {
            for i in c.refs.compactMap({ id in vertices.firstIndex { $0.id == id } }) {
                let points = [candidate.vertices[i].position] + (candidate.vertices[i].spline?.points ?? []) + [candidate.vertices[next(i)].position]
                guard zip(points, points.dropFirst()).allSatisfy({ length($1 - $0) >= 0.001 }) else {
                    throw CADFailure.message("\(c.kind.title): la curva quedaría degenerada. Se conserva el último estado válido.")
                }
            }
        }
        self = candidate
    }
}
