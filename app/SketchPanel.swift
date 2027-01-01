import SwiftUI
import simd

/// Something the user can choose as a reference. A vertex names both its point and the side that begins there.
struct SketchPick: Hashable {
    enum Element { case point, segment, circle }
    let element: Element
    let id: UUID
}

extension PolygonSketch {
    var sides: [Int] { vertices.indices.filter(hasSide) }

    /// The index ranges of the contours, in the order they are stored.
    var contours: [Range<Int>] {
        var result: [Range<Int>] = []
        while (result.last?.upperBound ?? 0) < vertices.count { result.append(contourRange(result.last?.upperBound ?? 0)) }
        return result
    }

    func contourName(_ r: Range<Int>) -> String {
        let first = vertices[r.lowerBound]
        let kind = if isProjected(vertex: r.lowerBound) {
            "Referencia vinculada"
        } else if first.construction == true {
            r.count == 1 ? "Punto auxiliar" : r.count == 2 ? "Línea auxiliar" : "Contorno auxiliar"
        } else if first.contour == nil {
            isPath ? "Trayectoria" : "Contorno principal"
        } else {
            "Contorno \((contours.firstIndex(of: r) ?? 0) + 1)"
        }
        return kind + (r.count == 1 ? " · P\(r.lowerBound+1)" : " · P\(r.lowerBound+1)–P\(r.upperBound)")
    }

    func isAuxiliaryCircle(_ h: Int) -> Bool {
        openingIDs.map { $0.indices.contains(h) && constructionOpenings?.contains($0[h]) == true } ?? false
    }

    func isLinked(circle h: Int) -> Bool {
        openingIDs.map { $0.indices.contains(h) && readOnlyIDs.contains($0[h]) } ?? false
    }

    func circleName(_ h: Int) -> String {
        (isLinked(circle: h) ? "Círculo vinculado " : isAuxiliaryCircle(h) ? "Círculo auxiliar " : "Hueco ") + "\(h+1)"
    }

    var pickable: [SketchPick] {
        vertices.compactMap(\.id).map { SketchPick(element: .point, id: $0) }
            + (openingIDs ?? []).map { SketchPick(element: .point, id: $0) }
            + sides.compactMap { vertices[$0].id }.map { SketchPick(element: .segment, id: $0) }
            + (openingIDs ?? []).map { SketchPick(element: .circle, id: $0) }
    }

    private func index(_ id: UUID) -> Int? { vertices.firstIndex { $0.id == id } }
    private func opening(_ id: UUID) -> SIMD3<Double>? {
        openingIDs?.firstIndex(of: id).flatMap { openings.indices.contains($0) ? openings[$0] : nil }
    }

    func position(_ id: UUID) -> SIMD2<Double>? {
        index(id).map { vertices[$0].position } ?? opening(id).map { SIMD2($0.x, $0.y) }
    }

    /// Center and radius of the arc on side `i`, and its signed sweep in radians. Nil on a straight side.
    func arc(on i: Int) -> (center: SIMD2<Double>, radius: Double, sweep: Double)? {
        let sweep = (vertices[i].arcDegrees ?? 0) * .pi / 180
        guard abs(sweep) > 1e-10 else { return nil }
        let v = vector(i)
        return (vertices[i].position + v/2 + SIMD2(-v.y, v.x) * (0.5 / tan(sweep/2)),
                length(v) / (2 * abs(sin(sweep/2))), sweep)
    }

    func name(_ pick: SketchPick) -> String {
        if let h = openingIDs?.firstIndex(of: pick.id) {
            return pick.element == .point ? "Centro del \(circleName(h).lowercased())" : circleName(h)
        }
        guard let i = index(pick.id) else { return "?" }
        let auxiliary = isProjected(vertex: i) ? " (referencia vinculada)" : vertices[i].construction == true ? " (auxiliar)" : ""
        if pick.element == .point { return "P\(i+1)" + auxiliary }
        return (vertices[i].spline != nil ? "Spline " : arc(on: i) == nil ? "" : "Arco ") + segmentName(i) + auxiliary
    }

    /// What each reference of a constraint stands for.
    func picks(of c: SketchConstraint) -> [SketchPick] {
        c.refs.enumerated().map { k, id in
            let element: SketchPick.Element = switch c.kind {
            case .coincident, .horizontal, .vertical, .distance: .point
            case .symmetric: k < 2 ? .point : .segment
            case .fixed: opening(id) == nil ? .point : .circle
            default: opening(id) == nil ? .segment : .circle
            }
            return SketchPick(element: element, id: id)
        }
    }

    /// The constraint the chosen elements allow, with the measure they have now so that nothing moves.
    func constraint(_ kind: SketchConstraint.Kind, from picks: [SketchPick]) -> SketchConstraint? {
        // Points first and circles last, keeping the order of choice within each.
        let sorted = [SketchPick.Element.point, .segment, .circle].flatMap { element in picks.filter { $0.element == element } }
        let shape = sorted.map(\.element)
        let fits = switch kind {
        case .coincident, .horizontal, .vertical, .distance: shape == [.point, .point]
        case .parallel, .perpendicular, .angle: shape == [.segment, .segment]
        case .tangent: shape == [.segment, .segment] || shape == [.segment, .circle]
        case .equal: shape == [.segment, .segment] || shape == [.circle, .circle]
        case .concentric: shape.count == 2 && !shape.contains(.point)
        case .symmetric: shape == [.point, .point, .segment]
        case .radius, .diameter: shape == [.segment] || shape == [.circle]
        case .fixed: shape == [.point] || shape == [.circle]
        case .rigid: shape == [.segment]
        case .smooth, .curvature: shape == [.segment, .segment] || shape == [.segment] && index(sorted[0].id).map { next($0) == $0 } == true
        }
        guard fits else { return nil }
        // What is linked does not move anyway.
        if kind == .fixed || kind == .rigid, readOnlyIDs.contains(sorted[0].id) { return nil }
        // An axis through one of the points would force both together.
        if kind == .symmetric, let i = index(sorted[2].id),
           !Set([vertices[i], vertices[next(i)]].compactMap(\.id)).isDisjoint(with: [sorted[0].id, sorted[1].id]) { return nil }
        var result = SketchConstraint(kind: kind, refs: sorted.map(\.id))
        if kind == .smooth || kind == .curvature {
            if result.refs.count == 1 { result.refs += result.refs }
            var trial = self
            trial.constraints = [result]
            trial.pruneConstraints() // Only the solver knows which sides are consecutive.
            guard trial.constraints != nil else { return nil }
        }
        switch kind {
        case .distance:
            guard let a = position(result.refs[0]), let b = position(result.refs[1]) else { return nil }
            result.value = length(b - a)
        case .angle:
            guard let i = index(result.refs[0]), let j = index(result.refs[1]) else { return nil }
            let a = vector(i), b = vector(j)
            result.value = atan2(a.x*b.y - a.y*b.x, dot(a, b)) * 180 / .pi
        case .radius, .diameter:
            guard let radius = opening(result.refs[0])?.z ?? index(result.refs[0]).flatMap({ arc(on: $0)?.radius }) else { return nil }
            result.value = kind == .diameter ? 2 * radius : radius
        default: break
        }
        var trial = self
        trial.constraints = [result]
        return (try? trial.checkConstraints()) == nil ? nil : result
    }

    /// The element under a click, in sketch millimetres. Points win over the lines that reach them.
    func pick(near p: SIMD2<Double>, tolerance: Double) -> SketchPick? {
        let points = pickable.filter { $0.element == .point }.map { ($0, length(position($0.id)! - p)) }
        if let hit = points.min(by: { $0.1 < $1.1 }), hit.1 <= tolerance { return hit.0 }
        var curves: [(SketchPick, Double)] = []
        for i in sides {
            guard let id = vertices[i].id else { continue }
            let a = vertices[i].position, b = vertices[next(i)].position, v = b - a
            var distance = length(p - a - v * min(1, max(0, dot(p - a, v) / max(dot(v, v), 1e-12))))
            if let arc = arc(on: i) {
                let from = a - arc.center, to = p - arc.center
                var angle = atan2(from.x*to.y - from.y*to.x, dot(from, to)) // Counterclockwise from the start.
                if angle * arc.sweep < 0 { angle += arc.sweep > 0 ? 2 * .pi : -2 * .pi }
                distance = abs(angle) <= abs(arc.sweep) ? abs(length(to) - arc.radius) : min(length(p - a), length(p - b))
            }
            if vertices[i].spline != nil { distance = nearest(side: i, to: p).distance }
            curves.append((SketchPick(element: .segment, id: id), distance))
        }
        for (id, hole) in zip(openingIDs ?? [], openings) {
            curves.append((SketchPick(element: .circle, id: id), abs(length(p - SIMD2(hole.x, hole.y)) - hole.z)))
        }
        return curves.min { $0.1 < $1.1 }.flatMap { $0.1 <= tolerance ? $0.0 : nil }
    }
}

extension Feature {
    /// The formulas left once `sketch` replaces the profile: one whose dimension is gone would reject the step.
    func formulas(keeping sketch: PolygonSketch) -> [String: String]? {
        let names = Set((sketch.constraints ?? []).map { "c.\($0.id.uuidString)" })
        let kept = formulas?.filter { !$0.key.hasPrefix("c.") || names.contains($0.key) }
        return kept?.isEmpty == false ? kept : nil
    }
}

struct SketchStatus: Equatable {
    enum State { case computing, under, defined, redundant, incompatible }
    let state: State
    let text: String

    init(_ diagnosis: SketchDiagnosis?, discarded: Bool) {
        guard let diagnosis else { (state, text) = (.computing, "Calculando…"); return }
        guard !discarded, let freedom = diagnosis.freedom else {
            (state, text) = (.incompatible, discarded ? "Incompatible · cambio descartado"
                : diagnosis.converged ? "Incompatible" : "Sin convergencia")
            return
        }
        let pending = "\(freedom) \(freedom == 1 ? "grado pendiente" : "grados pendientes")"
        if !diagnosis.redundant.isEmpty || !diagnosis.dependent.isEmpty { (state, text) = (.redundant, "Redundante · " + pending) }
        else if freedom == 0 { (state, text) = (.defined, "Completamente definido") }
        else { (state, text) = (.under, "Subdefinido · " + pending) }
    }

    var icon: String {
        switch state {
        case .computing: "hourglass"
        case .under: "circle.dashed"
        case .defined: "lock.fill"
        case .redundant: "exclamationmark.triangle.fill"
        case .incompatible: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch state {
        case .computing: .secondary
        case .under: .blue
        case .defined: .green
        case .redundant: .orange
        case .incompatible: .red
        }
    }
}

/// Chooses geometry, adds constraints to it and lists the ones there are.
struct ConstraintPanel: View {
    let sketch: PolygonSketch
    /// The discarded sketch while there is one, so that its conflicting constraint can be seen.
    let shown: PolygonSketch
    let diagnosis: SketchDiagnosis?
    let formulas: [String: String]
    @Binding var picks: [SketchPick]
    let change: ((inout PolygonSketch) throws -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Haz clic en puntos, segmentos o huecos, o elígelos aquí. El orden importa en el ángulo.")
                .font(.caption).foregroundStyle(.secondary)
            Menu("Elegir elementos") {
                group("Puntos", .point)
                group("Segmentos", .segment)
                group("Círculos", .circle)
            }
            if !picks.isEmpty {
                Text("Elegido: " + picks.map(sketch.name).joined(separator: ", ")).font(.callout)
                Button("Quitar selección") { picks = [] }
            }
            Text("Continuidad entre lados seguidos: G0, comparten vértice (ya lo hacen); G1, además llegan con la misma dirección, sin esquina; G2, además con la misma curvatura.")
                .font(.caption).foregroundStyle(.secondary)
            Menu("Añadir restricción") {
                ForEach(SketchConstraint.Kind.allCases, id: \.self) { kind in
                    let candidate = sketch.constraint(kind, from: picks)
                    Button("\(kind.title) (\(needs(kind)))") {
                        guard let candidate else { return }
                        change {
                            $0.constraints = ($0.constraints ?? []) + [candidate]
                            try $0.checkConstraints()
                        }
                        picks = []
                    }.disabled(candidate == nil)
                }
            }
            Divider()
            let list = shown.constraints ?? []
            Text("Restricciones · \(list.count)").font(.headline)
            if list.isEmpty { Text("Ninguna todavía.").foregroundStyle(.secondary) }
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(list) { row($0) }
            }
        }
    }

    private func needs(_ kind: SketchConstraint.Kind) -> String {
        switch kind {
        case .coincident, .horizontal, .vertical, .distance: "2 puntos"
        case .parallel, .perpendicular, .angle: "2 segmentos"
        case .tangent: "segmento y segmento o círculo"
        case .equal: "2 segmentos o 2 círculos"
        case .concentric: "2 círculos o arcos"
        case .symmetric: "2 puntos y 1 eje"
        case .radius, .diameter: "círculo o arco"
        case .fixed: "punto o círculo"
        case .rigid: "segmento"
        case .smooth, .curvature: "2 lados consecutivos"
        }
    }

    private func group(_ title: String, _ element: SketchPick.Element) -> some View {
        let items = sketch.pickable.filter { $0.element == element }
        return Menu(title) {
            ForEach(items, id: \.self) { pick in
                Toggle(sketch.name(pick), isOn: Binding(get: { picks.contains(pick) }, set: { on in
                    picks.removeAll { $0 == pick }
                    if on { picks.append(pick) }
                }))
            }
        }.disabled(items.isEmpty)
    }

    @ViewBuilder private func row(_ c: SketchConstraint) -> some View {
        let applied = sketch.constraints?.contains { $0.id == c.id } == true
        let elements = shown.picks(of: c).map(shown.name).joined(separator: ", ")
        let mark: (String, String, Color)? = diagnosis?.incompatible.contains(c.id) == true
            ? ("Incompatible", "xmark.octagon.fill", .red)
            : diagnosis?.redundant.contains(c.id) == true ? ("Redundante", "exclamationmark.triangle.fill", .orange)
            : applied ? nil : ("Descartada", "xmark.circle", .red)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                VStack(alignment: .leading) {
                    Text(c.kind.title).bold()
                    Text(elements).font(.caption)
                }.accessibilityElement(children: .combine)
                Spacer()
                Button("Eliminar \(c.kind.title) de \(elements)", systemImage: "trash") {
                    change { $0.constraints?.removeAll { $0.id == c.id }; if $0.constraints?.isEmpty == true { $0.constraints = nil } }
                }.labelStyle(.iconOnly)
            }
            if let mark {
                Label(mark.0, systemImage: mark.1).font(.caption).foregroundStyle(mark.2)
            }
            if let value = c.value {
                let unit = c.kind == .angle ? "°" : " mm"
                if let formula = formulas["c.\(c.id.uuidString)"] {
                    Label("\(value.formatted())\(unit) = \(formula)", systemImage: "function").font(.caption)
                        .help("Cota ligada a una fórmula. Se cambia desde las variables del documento.")
                        .accessibilityLabel("Cota con fórmula \(formula), \(value.formatted())\(unit)")
                } else {
                    LabeledContent("Valor (\(unit.trimmingCharacters(in: .whitespaces)))") {
                        TextField("\(c.kind.title) de \(elements)", value: Binding(get: { value }, set: { new in
                            change {
                                guard let i = $0.constraints?.firstIndex(where: { $0.id == c.id }) else { return }
                                $0.constraints![i].value = new
                                try $0.checkConstraints()
                            }
                        }), format: .number).labelsHidden().disabled(!applied)
                    }
                }
            }
        }
    }
}
