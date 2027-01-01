import Foundation
import OtriformEngine
import simd

// Three-dimensional paths (phase 28, task 28.21): an open run of straight and spline sides, in millimetres.
// A side is named by the point where it begins. The curves are the `BSpline` of SketchSpline.swift.

struct Path3DSpline: Codable, Equatable {
    /// Through `points`, or shaped by them as control points. Either way they lie between the two ends of the side.
    var interpolated = true
    var points: [SIMD3<Double>]
}

struct Path3DPoint: Codable, Equatable {
    /// Names the side that begins here, so that a face of a sweep is not taken for another when points come and go.
    var id = UUID()
    var position: SIMD3<Double>
    /// Replaces the straight side that starts here.
    var spline: Path3DSpline?
    /// The two sides that meet here share their direction. One of them at least is a spline, which gets its derivative from it.
    var tangent: Bool?
}

/// Always valid: it is checked when built or decoded, and every edit is whole or not at all.
struct Path3D: Codable, Equatable {
    /// Counting the points of the splines.
    static let maxPoints = 128

    private(set) var points: [Path3DPoint]

    init(points: [Path3DPoint]) throws {
        self.points = points.map { var p = $0; if p.tangent == false { p.tangent = nil }; return p }
        try check()
    }

    private enum CodingKeys: CodingKey { case points }

    init(from decoder: Decoder) throws {
        try self.init(points: decoder.container(keyedBy: CodingKeys.self).decode([Path3DPoint].self, forKey: .points))
    }

    var hasSplines: Bool { points.contains { $0.spline != nil } }

    /// Both ends of side `i` and the spline points between them.
    private func through(_ i: Int) -> [SIMD3<Double>] {
        [points[i].position] + (points[i].spline?.points ?? []) + [points[i+1].position]
    }

    private func check() throws {
        let total = points.reduce(0) { $0 + 1 + ($1.spline?.points.count ?? 0) }
        guard points.count >= 2, total <= Self.maxPoints else {
            throw CADFailure.message("La trayectoria necesita de 2 a \(Self.maxPoints) puntos.")
        }
        let all = points.flatMap { [$0.position] + ($0.spline?.points ?? []) }
        guard all.allSatisfy({ p in (0..<3).allSatisfy { p[$0].isFinite && abs(p[$0]) <= 10000 } }) else {
            throw CADFailure.message("Coordenadas fuera de rango.")
        }
        guard points.last!.spline == nil else { throw CADFailure.message("El último punto no inicia ningún lado.") }
        for i in 0..<(points.count-1) {
            guard points[i].spline?.points.isEmpty != true else {
                throw CADFailure.message("La spline del lado \(i+1) no tiene puntos.")
            }
            let run = through(i)
            guard zip(run, run.dropFirst()).allSatisfy({ length($1 - $0) >= 0.001 }) else {
                throw CADFailure.message("El lado \(i+1) tiene longitud cero: separa los puntos coincidentes.")
            }
        }
        guard length(points.last!.position - points[0].position) >= 0.001 else {
            throw CADFailure.message("La trayectoria debe quedar abierta: separa sus extremos.")
        }
        for i in points.indices where points[i].tangent == true {
            guard canBeTangent(i) else {
                throw CADFailure.message("La tangencia en P\(i+1) requiere un punto interior junto a una spline.")
            }
            guard direction(at: i) != nil else {
                throw CADFailure.message("La tangencia en P\(i+1) no tiene dirección: el recorrido vuelve sobre sí mismo.")
            }
        }
    }

    private func canBeTangent(_ i: Int) -> Bool {
        i > 0 && i < points.count-1 && (points[i-1].spline != nil || points[i].spline != nil)
    }

    /// The direction of travel at a tangent point: that of the straight side, or halfway between those of the two splines.
    private func direction(at i: Int) -> SIMD3<Double>? {
        let before = through(i-1), after = through(i)
        let into = normalize(points[i].position - before[before.count-2]), out = normalize(after[1] - points[i].position)
        if points[i-1].spline == nil { return into }
        if points[i].spline == nil { return out }
        return length(into + out) > 1e-6 ? normalize(into + out) : nil
    }

    /// The exact curve of side `i`, nil for a straight one. `evaluate` on it serves for drawing and selecting.
    func curve(side i: Int) -> BSpline<SIMD3<Double>>? {
        guard points.indices.contains(i), let spline = points[i].spline else { return nil }
        var run = through(i)
        let start = points[i].tangent == true ? direction(at: i) : nil
        let end = points[i+1].tangent == true ? direction(at: i+1) : nil
        let first = length(run[1] - run[0]), last = length(run[run.count-1] - run[run.count-2])
        guard spline.interpolated else {
            // One more control point on the tangent fixes the derivative and leaves the given ones where they are.
            if let end { run.insert(run[run.count-1] - end * (last/3), at: run.count-1) }
            if let start { run.insert(run[0] + start * (first/3), at: 1) }
            return BSpline(run, interpolated: false)
        }
        let t = BSpline.parameters(run)
        return BSpline(run, interpolated: true, startDerivative: start.map { $0 * (first / t[1]) },
                       endDerivative: end.map { $0 * (last / (1 - t[t.count-2])) })
    }

    // MARK: Editing

    private func requirePoint(_ i: Int) throws {
        guard points.indices.contains(i) else { throw CADFailure.message("El punto de la trayectoria no existe.") }
    }

    private func requireSide(_ i: Int) throws {
        guard i >= 0, i < points.count-1 else { throw CADFailure.message("El lado de la trayectoria no existe.") }
    }

    private func requireControl(_ i: Int, _ k: Int) throws {
        try requireSide(i)
        guard points[i].spline?.points.indices.contains(k) == true else {
            throw CADFailure.message("El punto de la spline no existe.")
        }
    }

    /// A tangent mark that the new shape cannot have goes away.
    private mutating func commit(_ edited: [Path3DPoint]) throws {
        var result = self
        result.points = edited
        for i in edited.indices where !result.canBeTangent(i) { result.points[i].tangent = nil }
        self = try Path3D(points: result.points)
    }

    mutating func movePoint(_ i: Int, to position: SIMD3<Double>) throws {
        try requirePoint(i)
        var edited = points
        edited[i].position = position
        try commit(edited)
    }

    /// The new point becomes number `i`, from 0 (before the start) to `points.count` (after the end).
    /// Inside a straight side it splits it; a spline takes control points instead.
    mutating func insertPoint(_ position: SIMD3<Double>, at i: Int) throws {
        guard i >= 0, i <= points.count else { throw CADFailure.message("El punto de la trayectoria no existe.") }
        guard i == 0 || i == points.count || points[i-1].spline == nil else {
            throw CADFailure.message("Ese lado es una spline: añade un punto de control.")
        }
        var edited = points
        edited.insert(Path3DPoint(position: position), at: i)
        try commit(edited)
    }

    /// The two sides around it become one, a spline with the points of both if either had them.
    mutating func removePoint(_ i: Int) throws {
        try requirePoint(i)
        var edited = points
        if i == points.count-1 {
            edited[i-1].spline = nil
        } else if i > 0, var spline = edited[i-1].spline ?? edited[i].spline {
            spline.points = (edited[i-1].spline?.points ?? []) + (edited[i].spline?.points ?? [])
            edited[i-1].spline = spline
        }
        edited.remove(at: i)
        try commit(edited)
    }

    /// Makes side `i` a spline, changes it, or with nil makes it straight again.
    mutating func setSpline(_ i: Int, _ spline: Path3DSpline?) throws {
        try requireSide(i)
        var edited = points
        edited[i].spline = spline
        try commit(edited)
    }

    /// A straight side becomes an interpolated spline with this point.
    mutating func insertControl(_ position: SIMD3<Double>, side i: Int, at k: Int) throws {
        try requireSide(i)
        var spline = points[i].spline ?? Path3DSpline(points: [])
        guard k >= 0, k <= spline.points.count else { throw CADFailure.message("El punto de la spline no existe.") }
        spline.points.insert(position, at: k)
        try setSpline(i, spline)
    }

    mutating func moveControl(side i: Int, _ k: Int, to position: SIMD3<Double>) throws {
        try requireControl(i, k)
        var spline = points[i].spline!
        spline.points[k] = position
        try setSpline(i, spline)
    }

    /// The last point takes the spline with it and leaves a straight side.
    mutating func removeControl(side i: Int, _ k: Int) throws {
        try requireControl(i, k)
        var spline = points[i].spline!
        spline.points.remove(at: k)
        try setSpline(i, spline.points.isEmpty ? nil : spline)
    }

    mutating func setTangent(_ i: Int, _ tangent: Bool) throws {
        try requirePoint(i)
        var edited = points
        edited[i].tangent = tangent
        self = try Path3D(points: edited) // Not `commit`: asking for an impossible mark is an error.
    }
}

// MARK: Engine

extension Path3D {
    /// Calls `body` with the path as `fx_validate_path3` and `fx_sweep3` take it; the pointers live only during the call.
    func withEnginePath<T>(_ body: (UnsafePointer<FXPath3>) throws -> T) rethrows -> T {
        var release: [() -> Void] = []
        defer { release.forEach { $0() } }
        func keep<E>(_ list: [E]) -> UnsafePointer<E> {
            let buffer = UnsafeMutableBufferPointer<E>.allocate(capacity: list.count)
            _ = buffer.initialize(from: list)
            release.append { buffer.deallocate() } // Plain C values: nothing to deinitialize.
            return UnsafePointer(buffer.baseAddress!)
        }
        func vector(_ p: SIMD3<Double>) -> FXVector { FXVector(x: p.x, y: p.y, z: p.z) }
        let spans = points.indices.compactMap { i in
            curve(side: i).map { c in
                FXSpline3(side: i, poles: keep(c.poles.map(vector)), poleCount: c.poles.count, knots: keep(c.knots),
                          mults: keep(c.mults.map(Int32.init)), knotCount: c.knots.count, degree: Int32(c.degree))
            }
        }
        var path = FXPath3(points: keep(points.map { vector($0.position) }), count: points.count,
                           splines: spans.isEmpty ? nil : keep(spans), splineCount: spans.count)
        return try body(&path)
    }
}
