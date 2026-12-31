import Foundation
import OtriformEngine
import simd

enum SegmentRule: String, Codable, CaseIterable {
    case free = "Libre", horizontal = "Horizontal", vertical = "Vertical", rigid = "Rígido"

    case parallel = "Paralelo", perpendicular = "Perpendicular", tangent = "Tangente"
    case equal = "Igual cuerda"
    var usesReference: Bool { self == .parallel || self == .perpendicular || self == .equal }
    var relative: Bool { usesReference || self == .tangent }

    func links(_ axis: Int) -> Bool {
        self == .rigid || (axis == 0 ? self == .vertical : self == .horizontal)
    }
}

struct SketchVertex: Codable, Equatable {
    /// Names the side that begins here. Older documents have none until they are opened.
    var id: UUID? = UUID()
    var position: SIMD2<Double>
    var arcDegrees: Double?
    var reference: Int?
    var lockedLength: Double?
    var fixed: Bool?
    /// Nil is the main contour. The vertices of a contour are together, the main one first.
    var contour: UUID?
    /// Auxiliary geometry: solved like the rest, never part of a solid. Shared by the whole contour, which stays open.
    var construction: Bool?
    var rule: SegmentRule = .free  // Applies to the segment starting at this vertex.

    /// The same vertex drawn twice is equal, although each has its own name.
    static func == (a: Self, b: Self) -> Bool {
        a.position == b.position && a.arcDegrees == b.arcDegrees && a.reference == b.reference
            && a.lockedLength == b.lockedLength && a.fixed == b.fixed && a.rule == b.rule
            && a.contour == b.contour && a.construction == b.construction
    }
}

struct SketchSupport: Codable, Equatable {
    let body: UUID
    var face: UInt32
    var reference: FaceReference?
}

/// A rule between parts of a sketch, solved together with all the others.
/// `refs` name vertices (a point, or the side that begins there) and openings (circles). See README-FASE-28.md.
struct SketchConstraint: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case coincident, horizontal, vertical, parallel, perpendicular, tangent, equal, concentric, symmetric
        case distance, angle, radius, diameter, fixed, rigid
    }
    var id = UUID()
    var kind: Kind
    var refs: [UUID]
    var value: Double? // mm or degrees
}

struct PolygonSketch: Codable, Equatable {
    var constraints: [SketchConstraint]?
    /// Openings that are construction circles.
    var constructionOpenings: [UUID]?
    /// Names the region bounded by the main contour, which has no contour id.
    static let mainContour = UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0))
    var openPath: Bool?
    var isPath: Bool { openPath == true }
    var support: SketchSupport?
    var opening: SIMD3<Double>?
    private(set) var extraOpenings: [SIMD3<Double>]?
    private(set) var openingIDs: [UUID]?
    var openings: [SIMD3<Double>] {
        get { (opening.map { [$0] } ?? []) + (extraOpenings ?? []) }
        set {
            var written = newValue
            let current = openings
            let ids = written.isEmpty ? [] : matched(written, to: self)
            // A circle with Punto fijo keeps its center and radius whatever is written.
            for (i, id) in ids.enumerated() where isFixed(id) {
                if let old = openingIDs?.firstIndex(of: id) { written[i] = current[old] }
            }
            openingIDs = ids.isEmpty ? nil : ids
            place(written)
            pruneConstraints()
        }
    }
    /// Removes that very opening: two equal ones cannot be told apart through `openings`.
    mutating func removeOpening(_ i: Int) {
        var list = openings
        list.remove(at: i)
        openingIDs?.remove(at: i)
        if list.isEmpty { openingIDs = nil }
        place(list)
        pruneConstraints()
    }
    /// Moves the openings without renaming them: the same number, in the same order.
    mutating func place(_ moved: [SIMD3<Double>]) {
        opening = moved.first
        extraOpenings = moved.count > 1 ? Array(moved.dropFirst()) : nil
    }
    var bores: [FXBore] { openings.map { FXBore(u: $0.x,v: $0.y,radius: $0.z) } }
    var plane = Plane.xy
    var planeName: String { support.map { "Cara \($0.face)" } ?? plane.title }

    static func regular(_ sides: Int, radius: Double = 15) -> PolygonSketch {
        PolygonSketch(vertices: (0..<sides).map { i in
            let a = 2 * Double.pi * Double(i) / Double(sides)
            return SketchVertex(position: SIMD2(cos(a),sin(a)) * radius)
        })
    }

    static var slot: PolygonSketch {
        PolygonSketch(vertices: [
            SketchVertex(position: [-10,-5], rule: .horizontal),
            SketchVertex(position: [10,-5], arcDegrees: 180, rule: .vertical),
            SketchVertex(position: [10,5], rule: .horizontal),
            SketchVertex(position: [-10,5], arcDegrees: 180, rule: .vertical)
        ])
    }

    var vertices: [SketchVertex] = []
    var points: [FXPoint] { vertices.map { FXPoint(u: $0.position.x, v: $0.position.y, bulge: tan(($0.arcDegrees ?? 0) * .pi / 720)) } }

    /// An opening equal to an old one keeps its name, and the others do so by position when there are as many as before.
    private func matched(_ new: [SIMD3<Double>], to old: PolygonSketch) -> [UUID] {
        guard let ids = old.openingIDs, ids.count == old.openings.count else { return new.map { _ in UUID() } }
        var free = Set(ids.indices)
        var result = new.map { opening -> UUID? in
            guard let i = free.sorted().first(where: { old.openings[$0] == opening }) else { return nil }
            free.remove(i)
            return ids[i]
        }
        for i in result.indices where result[i] == nil && new.count == ids.count && free.remove(i) != nil { result[i] = ids[i] }
        return result.map { $0 ?? UUID() }
    }

    /// Names whatever has none, always in the same way for the same document.
    mutating func identify(in feature: UUID) {
        for i in vertices.indices where vertices[i].id == nil { vertices[i].id = UUID(derivedFrom: "\(feature.uuidString)/v\(i)") }
        if !openings.isEmpty, openingIDs?.count != openings.count {
            openingIDs = openings.indices.map { UUID(derivedFrom: "\(feature.uuidString)/h\($0)") }
        }
    }

    /// For a profile that was written again from scratch, as the assistant does. A side goes on being the same one when it
    /// begins at the same point, or has the same place among as many, and in both cases runs in about the same direction.
    mutating func keepIDs(of old: PolygonSketch) {
        func aligned(_ i: Int, _ j: Int) -> Bool { dot(normalize(vector(i)), normalize(old.vector(j))) > 0.7 }
        var free = Set(old.vertices.indices), found: [Int: Int] = [:]
        for i in vertices.indices {
            guard let j = free.sorted().first(where: { old.vertices[$0].position == vertices[i].position && aligned(i, $0) }) else { continue }
            free.remove(j)
            found[i] = j
        }
        if vertices.count == old.vertices.count {
            for i in vertices.indices where found[i] == nil && free.contains(i) && aligned(i, i) { found[i] = i }
        }
        // Constraints written on the new profile follow their geometry to the kept names.
        var names: [UUID: UUID] = [:]
        for (i, j) in found {
            if let new = vertices[i].id, let kept = old.vertices[j].id { names[new] = kept }
            vertices[i].id = old.vertices[j].id
        }
        if !openings.isEmpty {
            let own = openingIDs ?? []
            openingIDs = matched(openings, to: old)
            for (new, kept) in zip(own, openingIDs ?? []) { names[new] = kept }
        }
        constraints = constraints?.map { c in
            var c = c
            c.refs = c.refs.map { names[$0] ?? $0 }
            return c
        }
    }

    func next(_ i: Int) -> Int { (i + 1) % vertices.count }

    func vector(_ i: Int) -> SIMD2<Double> {
        vertices[next(i)].position - vertices[i].position
    }

    func constrainedVector(_ i: Int) throws -> SIMD2<Double>? {
        let rule = vertices[i].rule
        let locked = vertices[i].lockedLength
        if let locked {
            guard (0.001...30000).contains(locked), length(vector(i)) >= 0.001, rule != .equal else {
                throw CADFailure.message("Revisa la longitud fija de P\(i+1).")
            }
        }
        guard rule.relative else {
            return locked.map { normalize(vector(i)) * $0 }
        }
        let previous = (i + vertices.count - 1) % vertices.count
        let ref = rule == .tangent ? previous : (vertices[i].reference ?? previous)
        guard vertices.indices.contains(ref), ref != i, !isPath || ref < vertices.count-1, length(vector(ref)) >= 0.001,
              length(vector(i)) >= 0.001 else { throw CADFailure.message("Selecciona un segmento de referencia válido.") }
        if rule == .equal { return normalize(vector(i)) * length(vector(ref)) }
        let direction = normalize(vector(ref))
        let angle: Double
        if rule == .tangent {
            // End tangent of the incoming arc equals the start tangent of the outgoing arc.
            angle = ((vertices[previous].arcDegrees ?? 0) + (vertices[i].arcDegrees ?? 0)) * .pi/360
        } else {
            angle = rule == .parallel ? 0 : .pi/2
        }
        let rotated = direction * cos(angle) + SIMD2(-direction.y,direction.x) * sin(angle)
        let sign: Double = rule != .tangent && dot(rotated,vector(i)) < 0 ? -1 : 1
        return rotated * (sign * (locked ?? length(vector(i))))
    }

    mutating func trimCorner(_ i: Int, distance: Double) throws {
        let prev = (i + vertices.count - 1) % vertices.count
        guard !isPath || (i > 0 && i+1 < vertices.count), vertices.count < 128, distance >= 0.001, distance+0.001 < min(length(vector(prev)),length(vector(i))),
              vertices[prev].arcDegrees == nil, vertices[i].arcDegrees == nil,
              vertices[prev].rule != .rigid, vertices[i].rule != .rigid, vertices[i].fixed != true,
              vertices[prev].lockedLength == nil, vertices[i].lockedLength == nil else {
            throw CADFailure.message("Libera el punto y las dos rectas. Usa una distancia menor que ambos lados.")
        }
        try requireFree(points: [i], sides: [prev,i])
        let point = vertices[i].position
        let a = point - normalize(vector(prev)) * distance
        let b = point + normalize(vector(i)) * distance
        let corner = vertices[i].id
        for j in vertices.indices {
            if let ref = vertices[j].reference, ref >= i { vertices[j].reference = ref + 1 }
        }
        vertices[i].position = b
        vertices.insert(SketchVertex(position: a),at: i)
        pruneConstraints(lostPoints: Set([corner].compactMap { $0 }))
    }

    mutating func extendCorner(_ i: Int) throws {
        let prev = (i + vertices.count - 1) % vertices.count
        let j = next(i)
        guard !isPath || (i > 0 && i+2 < vertices.count), vertices.count > 3, [prev,i,j].allSatisfy({ vertices[$0].arcDegrees == nil && vertices[$0].rule != .rigid && vertices[$0].lockedLength == nil && vertices[$0].fixed != true }),
              !vertices.contains(where: { $0.reference == i }) else {
            throw CADFailure.message("Elige una recta sin referencias entre otras dos rectas libres.")
        }
        try requireFree(points: [i,j], sides: [prev,i,j])
        let a = vector(prev), b = vector(j)
        func cross2(_ u: SIMD2<Double>, _ v: SIMD2<Double>) -> Double { u.x*v.y-u.y*v.x }
        let det = cross2(a,b)
        let delta = vector(i)
        let t = cross2(delta,b)/det, u = cross2(a,delta)/det
        let point = vertices[i].position + a*t
        guard abs(det) > 1e-10, t >= 0, u >= 0, abs(point.x)<=10000, abs(point.y)<=10000 else {
            throw CADFailure.message("Los lados vecinos no se encuentran al prolongarlos.")
        }
        let ends = Set([vertices[i].id,vertices[j].id].compactMap { $0 })
        vertices[j].position = point
        vertices.remove(at: i)
        pruneConstraints(lostPoints: ends)
        repairReferences(afterRemoving: i)
    }

    private func isFixed(_ id: UUID?) -> Bool {
        constraints?.contains { $0.kind == .fixed && $0.refs.first == id } == true
    }

    /// Trimming and extending replace points and lengths: what Punto fijo, Rigidez or Distancia hold is not theirs to change.
    private func requireFree(points: [Int], sides: [Int]) throws {
        let held = points.contains { isFixed(vertices[$0].id) } || sides.contains { i in
            let ends: Set = [vertices[i].id, vertices[next(i)].id]
            return constraints?.contains {
                $0.kind == .rigid && $0.refs.first == vertices[i].id || $0.kind == .distance && Set($0.refs.map(Optional.some)) == ends
            } == true
        }
        guard !held else {
            throw CADFailure.message("Punto fijo, Rigidez o una distancia protegen esta geometría. Elimina la restricción antes.")
        }
    }

    /// Rigidez and Punto fijo hold what was there before an edit: the solver alone would only hold the edited values.
    private mutating func restoreUnlessHeld(_ old: PolygonSketch) throws {
        for c in constraints ?? [] where c.kind == .fixed || c.kind == .rigid {
            guard let i = vertices.firstIndex(where: { $0.id == c.refs.first }) else { continue }
            let change = c.kind == .fixed ? vertices[i].position - old.vertices[i].position : vector(i) - old.vector(i)
            guard length(change) < 1e-8 else {
                self = old
                throw CADFailure.message("\(c.kind.title) impide este cambio. Elimina la restricción para editar.")
            }
        }
    }

    /// The new point splits the closing side, so what was written about that side goes.
    mutating func appendVertex(_ position: SIMD2<Double>) {
        var lost: Set<UUID> = []
        if let last = vertices.indices.last {
            vertices[last].lockedLength = nil
            vertices[last].reference = nil
            vertices[last].rule = .free
            vertices[last].arcDegrees = nil
            if !isPath, let id = vertices[last].id { lost = [id] }
        }
        vertices.append(SketchVertex(position: position))
        pruneConstraints(lostSides: lost)
    }

    /// The side before the point merges with the removed one: neither keeps its rules.
    mutating func removeVertex(_ i: Int) {
        let previous = (i + vertices.count - 1) % vertices.count
        let merged = vertices[previous].id
        vertices[previous].lockedLength = nil
        vertices[previous].reference = nil
        vertices[previous].rule = .free
        vertices[previous].arcDegrees = nil
        vertices.remove(at: i)
        pruneConstraints(lostSides: Set([merged].compactMap { $0 }))
        repairReferences(afterRemoving: i)
    }

    mutating func repairReferences(afterRemoving i: Int) {
        for j in vertices.indices {
            guard let ref = vertices[j].reference else { continue }
            if ref == i {
                vertices[j].rule = .free
                vertices[j].reference = nil
            } else if ref > i { vertices[j].reference = ref - 1 }
        }
        pruneConstraints()
    }

    func validate() throws {
        if openings.count > 32 || openings.contains(where: { !(0.001...10000).contains($0.z) }) {
            throw CADFailure.message("Radio del hueco fuera de rango.")
        }
        if isPath {
            guard (2...128).contains(vertices.count), openings.isEmpty, support == nil,
                  vertices.last?.rule == .free, vertices.last?.arcDegrees == nil, vertices.last?.lockedLength == nil else {
                throw CADFailure.message("La trayectoria requiere de 2 a 128 puntos en un plano principal sin huecos.")
            }
        } else if !(3...128).contains(vertices.count) {
            throw CADFailure.message("El perfil necesita entre 3 y 128 vértices.")
        }
        try checkConstraintsHold()
        for i in vertices.indices {
            if let angle = vertices[i].arcDegrees, !(-180...180).contains(angle) {
                throw CADFailure.message("El arco admite de −180° a 180°.")
            }
            let rule = vertices[i].rule
            let d = vector(i)
            if let target = try constrainedVector(i), length(target-d) > 1e-7 {
                throw CADFailure.message("La relación del segmento \(i+1) no se cumple.")
            }
            if (rule == .horizontal && abs(d.y) > 1e-8) || (rule == .vertical && abs(d.x) > 1e-8) {
                throw CADFailure.message("La geometría no cumple la restricción del segmento \(i + 1).")
            }
        }
    }

    // Move each connected group by the same amount along its constrained axis.
    mutating func move(_ i: Int, to point: SIMD2<Double>, keeping anchor: Int? = nil) throws {
        // Lengths, relative rules and constraints need the solver. Plain rules move as connected groups.
        if anchor == nil, constraints?.isEmpty == false || vertices.contains(where: { $0.rule.relative || $0.lockedLength != nil }) {
            guard vertices[i].fixed != true,
                  constraints?.contains(where: { $0.kind == .fixed && $0.refs.first == vertices[i].id }) != true else {
                throw CADFailure.message("P\(i+1) está fijo. Libéralo para moverlo.")
            }
            try resolve(drag: (i, point))
            return
        }
        var result = vertices
        for axis in 0...1 {
            let delta = point[axis] - vertices[i].position[axis]
            guard delta != 0 else { continue }
            var visited: Set<Int> = []
            var stack = [i]
            while let j = stack.popLast() {
                guard visited.insert(j).inserted else { continue }
                guard vertices[j].fixed != true else {
                    throw CADFailure.message("P\(j+1) está fijo. Libéralo para moverlo.")
                }
                guard j != anchor else { throw CADFailure.message("Otra restricción impide cambiar esta cota.") }
                result[j].position[axis] += delta
                let previous = (j + vertices.count - 1) % vertices.count
                if vertices[j].rule.links(axis) { stack.append(next(j)) }
                if previous != anchor && vertices[previous].rule.links(axis) { stack.append(previous) }
            }
        }
        guard result.allSatisfy({ abs($0.position.x) <= 10000 && abs($0.position.y) <= 10000 }) else {
            throw CADFailure.message("Coordenadas fuera de rango.")
        }
        vertices = result
    }

    mutating func orient(_ i: Int, degrees: Double) throws {
        guard degrees.isFinite else { throw CADFailure.message("Ángulo no válido.") }
        let angle = degrees.truncatingRemainder(dividingBy: 360) * .pi / 180
        let target = vertices[i].position + SIMD2(cos(angle),sin(angle)) * length(vector(i))
        let old = self
        try move(next(i), to: target, keeping: i)
        vertices[i].reference = nil
        vertices[i].rule = .rigid
        try restoreUnlessHeld(old)
    }

    mutating func setSegment(_ i: Int, rule: SegmentRule, length mm: Double) throws {
        guard mm.isFinite, (0.001...30000).contains(mm) else { throw CADFailure.message("Longitud no válida.") }
        let d = vector(i)
        guard length(d) > 0 else { throw CADFailure.message("Separa los vértices coincidentes.") }

        let direction: SIMD2<Double>
        switch rule {
        case .horizontal: direction = SIMD2(d.x < 0 ? -1 : 1, 0)
        case .vertical: direction = SIMD2(0, d.y < 0 ? -1 : 1)
        case .free, .rigid, .equal, .parallel, .perpendicular, .tangent: direction = normalize(d)
        }
        let old = self
        if length(direction*mm-d) > 1e-10 {
            try move(next(i), to: vertices[i].position + direction * mm, keeping: i)
        }
        if rule.usesReference {
            if vertices[i].reference == nil {
                let count = vertices.count - (isPath ? 1 : 0)
                guard count > 1 else { throw CADFailure.message("Añade otro segmento como referencia.") }
                vertices[i].reference = (i + count - (rule == .parallel && count > 3 ? 2 : 1)) % count
            }
        } else { vertices[i].reference = nil }
        if vertices[i].lockedLength != nil {
            guard rule != .equal else { throw CADFailure.message("Libera la longitud antes de igualar cuerdas.") }
            vertices[i].lockedLength = mm
        }
        vertices[i].rule = rule
        try restoreUnlessHeld(old)
    }
}
