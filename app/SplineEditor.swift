import SwiftUI
import simd

// What the sketch editor does with splines (task 28.18). The curve and its editing are in SketchSpline.swift.

extension PolygonSketch {
    /// The spline drawn by clicking. In a path an open one continues the route, joined by a straight side when it
    /// does not start at its end; anywhere else it is `addSpline`. Returns the name of its side.
    @discardableResult
    mutating func drawSpline(_ positions: [SIMD2<Double>], closed: Bool, interpolated: Bool) throws -> UUID {
        guard isPath else { return try addSpline(positions, closed: closed, interpolated: interpolated) }
        guard !closed else { throw CADFailure.message("Una trayectoria es abierta: desactiva «Cerrada».") }
        guard positions.count >= 3 else { throw CADFailure.message("La spline necesita al menos 3 puntos.") }
        guard vertices.count + 3 <= 128 else { throw CADFailure.message("Máximo de 128 vértices.") }
        guard positions.allSatisfy({ abs($0.x) <= 10000 && abs($0.y) <= 10000 }) else {
            throw CADFailure.message("Coordenadas fuera de rango.")
        }
        var result = self
        let end = result.vertices.last { $0.contour == nil }?.position
        if end.map({ length($0 - positions[0]) >= 0.001 }) ?? true { result.appendVertex(positions[0]) }
        result.appendVertex(positions[positions.count-1])
        let side = result.vertices.lastIndex { $0.contour == nil }! - 1
        try result.makeSpline(side, interpolated: interpolated, points: Array(positions.dropFirst().dropLast()))
        self = result
        return vertices[side].id!
    }

    /// A new point in the stretch `gap`, from 0 (after the first end) to the number of points (before the last one).
    mutating func insertSplinePoint(_ i: Int, gap: Int) throws {
        guard vertices.indices.contains(i), let spline = vertices[i].spline, (0...spline.points.count).contains(gap) else {
            throw CADFailure.message("El tramo de la spline no existe.")
        }
        let through = [vertices[i].position] + spline.points + [vertices[next(i)].position]
        var at = (through[gap] + through[gap+1]) / 2
        if spline.interpolated {
            let t = SplineCurve.parameters(through)
            at = evaluate(side: i, at: (t[gap] + t[gap+1]) / 2).position
        }
        try insertSplinePoint(i, at: at)
    }

    /// The spline point next to an end: moving it turns the tangent there.
    func neighbor(_ i: Int, atEnd: Bool) -> Int { atEnd ? (vertices[i].spline?.points.count ?? 1) - 1 : 0 }

    /// Moves that point to a direction and distance seen from its end.
    mutating func setHandle(_ i: Int, atEnd: Bool, degrees: Double, distance: Double) throws {
        guard degrees.isFinite, (0.001...30000).contains(distance), let spline = vertices[i].spline, !spline.points.isEmpty else {
            throw CADFailure.message("Dirección o distancia no válidas.")
        }
        let angle = degrees.truncatingRemainder(dividingBy: 360) * .pi / 180
        let from = vertices[atEnd ? next(i) : i].position
        try moveSplinePoint(i, neighbor(i, atEnd: atEnd), to: from + SIMD2(cos(angle), sin(angle)) * distance)
    }

    /// The closest spline within `tolerance` of a click.
    func spline(near p: SIMD2<Double>, tolerance: Double) -> Int? {
        sides.filter { vertices[$0].spline != nil }.map { ($0, nearest(side: $0, to: p).distance) }
            .min { $0.1 < $1.1 }.flatMap { $0.1 <= tolerance ? $0.0 : nil }
    }

    /// Joints next to a curve that are neither tangent nor asked to be: a sweep may reject them.
    var sharpCurveCorners: [(from: Int, to: Int)] {
        sides.compactMap { i in
            let j = next(i)
            guard hasSide(j), [i, j].contains(where: { vertices[$0].spline != nil || (vertices[$0].arcDegrees ?? 0) != 0 }),
                  length(evaluate(side: i, at: 1).tangent - evaluate(side: j, at: 0).tangent) > 1e-6 else { return nil }
            let ids = Set([vertices[i].id, vertices[j].id].compactMap { $0 })
            let asked = constraints?.contains { ($0.kind == .smooth || $0.kind == .curvature) && Set($0.refs) == ids } == true
            return asked ? nil : (i, j)
        }
    }

    mutating func smoothCorner(_ from: Int, _ to: Int) throws {
        guard let a = vertices[from].id, let b = vertices[to].id else { return }
        constraints = (constraints ?? []) + [SketchConstraint(kind: .smooth, refs: [a, b])]
        try checkConstraints()
    }

    /// Curvature comb of the splines: a tooth from each sample away from the center of curvature, the longest `size` mm.
    func combs(size: Double) -> [[(on: SIMD2<Double>, tip: SIMD2<Double>)]] {
        let samples = sides.filter { vertices[$0].spline != nil }.map { i in
            let count = max(64, 8 * (vertices[i].spline!.points.count + 1))
            return (0...count).map { evaluate(side: i, at: Double($0) / Double(count)) }
        }
        guard let top = samples.joined().map({ abs($0.curvature) }).max(), top > 1e-9 else { return [] }
        return samples.map { $0.map { s in (s.position, s.position - SIMD2(-s.tangent.y, s.tangent.x) * (s.curvature / top * size)) } }
    }

    /// The tightest bend of a spline side, for those who cannot see the comb. Nil where it does not bend.
    func minimumRadius(side i: Int) -> Double? {
        let top = (0...128).map { abs(evaluate(side: i, at: Double($0) / 128).curvature) }.max()!
        return top > 1e-9 ? 1 / top : nil
    }
}

/// Points, tangents and conversion of the spline of the chosen side.
struct SplineControls: View {
    let sketch: PolygonSketch
    let side: Int
    let change: ((inout PolygonSketch) throws -> Void) -> Void

    private var spline: SketchSpline? { sketch.vertices.indices.contains(side) ? sketch.vertices[side].spline : nil }

    var body: some View {
        if let spline {
            VStack(alignment: .leading, spacing: 8) {
                Text(spline.interpolated ? "Spline por puntos de paso" : "Spline por puntos de control").font(.subheadline.bold())
                if let radius = sketch.minimumRadius(side: side) {
                    Text("Radio mínimo: \(radius.formatted(.number.precision(.fractionLength(0...2)))) mm").font(.caption)
                }
                Button("Convertir en recta") { change { try $0.removeSpline(side) } }
                handle(atEnd: false)
                handle(atEnd: true)
                insert(0, "Insertar punto al principio")
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(spline.points.indices, id: \.self) { row($0) }
                }
            }
        }
    }

    private func insert(_ gap: Int, _ title: String) -> some View {
        Button(title, systemImage: "plus.circle") { change { try $0.insertSplinePoint(side, gap: gap) } }
    }

    private func row(_ k: Int) -> some View {
        let name = "punto \(k+1) de la spline"
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Punto \(k+1)").bold()
                Spacer()
                Button("Insertar después del \(name)", systemImage: "plus.circle") {
                    change { try $0.insertSplinePoint(side, gap: k+1) }
                }
                Button("Eliminar \(name)", systemImage: "trash") { change { try $0.removeSplinePoint(side, k) } }
            }.labelStyle(.iconOnly)
            HStack {
                ForEach(0..<2, id: \.self) { axis in
                    let title = "\(axis == 0 ? "U" : "V") del \(name)"
                    TextField(title, value: Binding(get: {
                        guard let points = spline?.points, points.indices.contains(k) else { return 0 }
                        return points[k][axis]
                    }, set: { value in
                        guard var point = spline.flatMap({ $0.points.indices.contains(k) ? $0.points[k] : nil }) else { return }
                        point[axis] = value
                        change { try $0.moveSplinePoint(side, k, to: point) }
                    }), format: .number).labelsHidden().accessibilityLabel(title)
                }
            }
        }
    }

    @ViewBuilder private func handle(atEnd: Bool) -> some View {
        if let points = spline?.points, !points.isEmpty {
            let name = "P\((atEnd ? sketch.next(side) : side) + 1)" + (sketch.next(side) == side ? (atEnd ? " (llegada)" : " (salida)") : "")
            let v = points[sketch.neighbor(side, atEnd: atEnd)] - sketch.vertices[atEnd ? sketch.next(side) : side].position
            let degrees = atan2(v.y, v.x) * 180 / .pi, distance = length(v)
            let tangent = sketch.evaluate(side: side, at: atEnd ? 1 : 0).tangent
            Text("Tangente en \(name): \((atan2(tangent.y, tangent.x) * 180 / .pi).formatted(.number.precision(.fractionLength(0...1))))°")
                .font(.caption.bold())
            field("Ángulo al punto vecino (°)", "Ángulo al punto vecino en \(name)", degrees) {
                try $0.setHandle(side, atEnd: atEnd, degrees: $1, distance: distance)
            }
            field("Distancia (mm)", "Distancia al punto vecino en \(name)", distance) {
                try $0.setHandle(side, atEnd: atEnd, degrees: degrees, distance: $1)
            }
        }
    }

    private func field(_ title: String, _ label: String, _ value: Double,
                       _ set: @escaping (inout PolygonSketch, Double) throws -> Void) -> some View {
        LabeledContent(title) {
            TextField(label, value: Binding(get: { value }, set: { new in
                guard abs(new - value) > 1e-9 else { return }
                change { try set(&$0, new) }
            }), format: .number).labelsHidden().accessibilityLabel(label)
        }
    }
}
