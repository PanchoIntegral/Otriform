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

/// A cubic B-spline in place of the straight side that begins at a vertex.
struct SketchSpline: Codable, Equatable {
    /// Through `points`, or shaped by them as control points. Either way they lie between the two vertices.
    var interpolated: Bool
    var points: [SIMD2<Double>]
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
    var spline: SketchSpline?
    var rule: SegmentRule = .free  // Applies to the segment starting at this vertex.

    /// The same vertex drawn twice is equal, although each has its own name.
    static func == (a: Self, b: Self) -> Bool {
        a.position == b.position && a.arcDegrees == b.arcDegrees && a.reference == b.reference
            && a.lockedLength == b.lockedLength && a.fixed == b.fixed && a.rule == b.rule
            && a.contour == b.contour && a.construction == b.construction
            && a.spline == b.spline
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
        /// G1 and G2 where one side ends and the next one begins; `refs[0]` ends there when both orders fit.
        case smooth, curvature
    }
    var id = UUID()
    var kind: Kind
    var refs: [UUID]
    var value: Double? // mm or degrees
}

/// One region as the engine takes it: `loops[0]` is the boundary and the rest are holes; without loops, `bores[0]` is the boundary.
/// `vertexIDs` follows the points of all loops, as the side roles do, and `boreIDs` follows `bores`.
struct SketchRegion {
    let id: UUID
    let loops: [[FXPoint]]
    let vertexIDs: [UUID?]
    /// Of each loop in `loops`.
    let splines: [[SplineSide]]
    let bores: [FXBore]
    let boreIDs: [UUID]
}

/// Geometry of a body kept on the sketch plane. It follows the original until the link is removed.
struct SketchProjection: Codable, Equatable, Identifiable {
    var id = UUID()
    var body: UUID
    /// Exactly one of the two: an edge, or the outline of a face.
    var edge: EdgeReference?
    var face: FaceReference?
    /// Contours and openings written by this projection, in the order of the engine. Read-only while linked.
    var entities: [UUID] = []
    /// The edges of the body that the entities come from.
    var sources: [EdgeReference] = []
    /// For each entity, what each of its points (one for a circle) comes from, in the order of its vertices. They and not
    /// the order of the engine say what is what after a change.
    var keys: [[[ProjectionTag]]] = []
}

/// A source edge, as a place in `SketchProjection.sources`, and one of the `FXSource` roles.
struct ProjectionTag: Codable, Hashable {
    var edge: Int
    var role: Int
}

struct PolygonSketch: Codable, Equatable {
    var constraints: [SketchConstraint]?
    var projections: [SketchProjection]?
    /// Openings that are construction circles.
    var constructionOpenings: [UUID]?
    /// Names the region bounded by the main contour, which has no contour id.
    static let mainContour = UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0))
    /// Nil is `mainContour`, as in older documents. A region name never passes to another contour, so a main
    /// contour that goes away takes its name with it and the next one gets another.
    var mainName: UUID?
    var mainID: UUID { mainName ?? Self.mainContour }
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
            let linked = readOnlyIDs
            for (i, id) in ids.enumerated() where isFixed(id) || linked.contains(id) {
                if let old = openingIDs?.firstIndex(of: id) { written[i] = current[old] }
            }
            openingIDs = ids.isEmpty ? nil : ids
            constructionOpenings = constructionOpenings?.filter(ids.contains)
            place(written)
            pruneConstraints()
        }
    }
    /// Removes that very opening: two equal ones cannot be told apart through `openings`.
    mutating func removeOpening(_ i: Int) {
        if let id = openingIDs?[i], readOnlyIDs.contains(id) { return }
        var list = openings
        list.remove(at: i)
        openingIDs?.remove(at: i)
        constructionOpenings = constructionOpenings?.filter { openingIDs?.contains($0) == true }
        if list.isEmpty { openingIDs = nil }
        place(list)
        pruneConstraints()
    }
    /// Moves the openings without renaming them: the same number, in the same order.
    mutating func place(_ moved: [SIMD3<Double>]) {
        opening = moved.first
        extraOpenings = moved.count > 1 ? Array(moved.dropFirst()) : nil
    }
    /// Openings that make holes; `boreIDs` names them in the same order.
    private var solidOpenings: [Int] {
        openings.indices.filter { i in
            guard let ids = openingIDs, ids.indices.contains(i) else { return true }
            return constructionOpenings?.contains(ids[i]) != true
        }
    }
    var bores: [FXBore] { solidOpenings.map { openings[$0] }.map { FXBore(u: $0.x,v: $0.y,radius: $0.z) } }
    var boreIDs: [UUID] { solidOpenings.compactMap { i in openingIDs.flatMap { $0.indices.contains(i) ? $0[i] : nil } } }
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
    /// The main contour alone, for the engine functions that take one.
    var points: [FXPoint] { vertices.filter { $0.contour == nil && $0.construction != true }.map(Self.enginePoint) }
    private static func enginePoint(_ v: SketchVertex) -> FXPoint {
        FXPoint(u: v.position.x, v: v.position.y, bulge: tan((v.arcDegrees ?? 0) * .pi / 720))
    }

    /// The closed contours that make solids, the main one first. A path has none.
    var loops: [(id: UUID, points: [FXPoint], vertexIDs: [UUID?], splines: [SplineSide])] {
        guard !isPath else { return [] }
        return contourRanges.filter { vertices[$0.lowerBound].construction != true }.map { r in
            (contourID(r.lowerBound), vertices[r].map(Self.enginePoint), vertices[r].map(\.id), splines(in: r))
        }
    }

    /// `parents` is what `fx_regions` answers for `loops` and then `bores`. Even depth is a region, its direct children its holes.
    func regionIDs(parents: [Int]) throws -> [UUID] {
        let names = loops.map(\.id) + boreIDs
        guard parents.count == names.count, names.count == loops.count + bores.count,
              parents.allSatisfy({ $0 >= -1 && $0 < names.count }) else {
            throw CADFailure.message("Las regiones no corresponden a este boceto.")
        }
        return names.indices.filter { i in
            var depth = 0, j = parents[i]
            while j >= 0 && depth <= names.count { depth += 1; j = parents[j] }
            return depth % 2 == 0
        }.map { names[$0] }
    }

    func region(_ id: UUID, parents: [Int]) throws -> SketchRegion {
        guard try regionIDs(parents: parents).contains(id) else { throw CADFailure.message("La región elegida ya no existe.") }
        let loops = self.loops, bores = self.bores, boreIDs = self.boreIDs
        let i = (loops.map(\.id) + boreIDs).firstIndex(of: id)!
        let own = [i] + parents.indices.filter { parents[$0] == i }
        let outer = own.filter { $0 < loops.count }.map { loops[$0] }
        let round = own.filter { $0 >= loops.count }.map { $0 - loops.count }
        // The engine reads the first loop as the boundary, so a circle cannot have polygon holes.
        guard i < loops.count || outer.isEmpty else {
            throw CADFailure.message("Una región circular solo admite huecos circulares.")
        }
        return SketchRegion(id: id, loops: outer.map(\.points), vertexIDs: outer.flatMap(\.vertexIDs),
                            splines: outer.map(\.splines),
                            bores: round.map { bores[$0] }, boreIDs: round.map { boreIDs[$0] })
    }

    // MARK: Contours

    func contourID(_ i: Int) -> UUID { vertices[i].contour ?? mainID }

    /// The vertices of the contour of vertex `i`.
    func contourRange(_ i: Int) -> Range<Int> {
        let c = vertices[i].contour
        var a = i, b = i+1
        while a > 0 && vertices[a-1].contour == c { a -= 1 }
        while b < vertices.count && vertices[b].contour == c { b += 1 }
        return a..<b
    }

    private var contourRanges: [Range<Int>] {
        var result: [Range<Int>] = []
        while (result.last?.upperBound ?? 0) < vertices.count { result.append(contourRange(result.last?.upperBound ?? 0)) }
        return result
    }

    private func range(of contour: UUID) -> Range<Int>? {
        vertices.indices.first { contourID($0) == contour }.map(contourRange)
    }

    private func isOpen(_ i: Int) -> Bool { vertices[i].construction == true || isPath && vertices[i].contour == nil }

    /// Whether a side begins at vertex `i`. Construction contours and paths are open, and so is a contour of one or two
    /// points without a spline.
    func hasSide(_ i: Int) -> Bool {
        let r = contourRange(i)
        return i+1 < r.upperBound || !isOpen(i) && (r.count >= 3 || r.contains { vertices[$0].spline != nil })
    }

    func previous(_ i: Int) -> Int {
        let r = contourRange(i)
        return i > r.lowerBound ? i-1 : r.upperBound-1
    }

    /// Whether the first `count` vertices of `r` enclose something: three, or fewer with a spline.
    private func encloses(_ r: Range<Int>, count: Int) -> Bool {
        let splines = vertices[r.prefix(count)].compactMap(\.spline)
        return count >= 3 || count == 2 && !splines.isEmpty || count == 1 && splines.first.map { $0.points.count >= 2 } == true
    }

    private mutating func insert(_ vertex: SketchVertex, at i: Int) {
        for j in vertices.indices {
            if let ref = vertices[j].reference, ref >= i { vertices[j].reference = ref + 1 }
        }
        vertices.insert(vertex, at: i)
    }

    private func requireRoom(vertices added: Int) throws {
        guard vertices.count + added <= 128 else { throw CADFailure.message("Máximo de 128 vértices.") }
    }

    private func checkPosition(_ p: SIMD2<Double>) throws {
        guard abs(p.x) <= 10000, abs(p.y) <= 10000 else { throw CADFailure.message("Coordenadas fuera de rango.") }
    }

    /// A normal contour becomes the main one if there is none; a construction one stays open. Returns the contour id.
    @discardableResult
    mutating func addContour(_ positions: [SIMD2<Double>], construction: Bool = false) throws -> UUID {
        guard !positions.isEmpty else { throw CADFailure.message("El contorno necesita puntos.") }
        guard construction || !isPath else { throw CADFailure.message("Una trayectoria tiene un solo recorrido.") }
        try requireRoom(vertices: positions.count)
        try positions.forEach(checkPosition)
        let main = !construction && !vertices.contains { $0.contour == nil }
        let id = main ? mainID : UUID()
        for (k, p) in positions.enumerated() {
            insert(SketchVertex(position: p, contour: main ? nil : id, construction: construction ? true : nil),
                   at: main ? k : vertices.count)
        }
        return id
    }

    /// Returns the name of the point.
    @discardableResult
    mutating func addPoint(_ position: SIMD2<Double>) throws -> UUID {
        try addContour([position], construction: true)
        return vertices[vertices.count-1].id!
    }

    /// A construction line or axis. Returns the name of its segment, which is also that of its first point.
    @discardableResult
    mutating func addLine(_ a: SIMD2<Double>, _ b: SIMD2<Double>) throws -> UUID {
        guard length(b-a) >= 0.001 else { throw CADFailure.message("Separa los vértices coincidentes.") }
        try addContour([a,b], construction: true)
        return vertices[vertices.count-2].id!
    }

    /// Returns the name of the circle.
    @discardableResult
    mutating func addCircle(_ center: SIMD2<Double>, radius: Double, construction: Bool = false) throws -> UUID {
        try checkPosition(center)
        guard openings.count < 32 else { throw CADFailure.message("Máximo de 32 círculos.") }
        guard (0.001...10000).contains(radius) else { throw CADFailure.message("Radio del hueco fuera de rango.") }
        openings.append([center.x, center.y, radius])
        let id = openingIDs![openings.count-1]
        if construction { constructionOpenings = (constructionOpenings ?? []) + [id] }
        return id
    }

    /// `id` is a contour or a circle. A closed contour keeps its closing side as a repeated point held by a coincidence,
    /// which goes away when it closes again.
    mutating func setConstruction(_ id: UUID, _ on: Bool) throws {
        if openingIDs?.contains(id) == true {
            guard !readOnlyIDs.contains(id) else { throw Self.linked }
            let others = (constructionOpenings ?? []).filter { $0 != id }
            let list = others + (on ? [id] : [])
            constructionOpenings = list.isEmpty ? nil : list
            return
        }
        guard let r = range(of: id) else { throw CADFailure.message("El contorno no existe.") }
        try requireUnlinked([r.lowerBound])
        let first = r.lowerBound, last = r.upperBound-1
        guard (vertices[first].construction == true) != on else { return }
        if on {
            guard !(isPath && vertices[first].contour == nil) else {
                throw CADFailure.message("La trayectoria no puede ser geometría auxiliar.")
            }
            let closing = !isOpen(first) && hasSide(last)
            if closing {
                try requireRoom(vertices: 1)
                // The first point loses the side before it.
                if vertices[first].rule == .tangent { vertices[first].rule = .free }
                else if vertices[first].rule.usesReference && vertices[first].reference == nil { vertices[first].reference = last }
                if vertices[first].id == nil { vertices[first].id = UUID() }
                let end = SketchVertex(position: vertices[first].position, contour: vertices[first].contour)
                insert(end, at: r.upperBound)
                constraints = (constraints ?? []) + [SketchConstraint(kind: .coincident, refs: [vertices[first].id!, end.id!])]
            }
            // The auxiliary contour keeps its name; the next main one gets another.
            if vertices[first].contour == nil { mainName = UUID() }
            for i in first..<(first + r.count + (closing ? 1 : 0)) {
                vertices[i].contour = id
                vertices[i].construction = true
            }
            // shortcut: a tangency across the closing corner is dropped; keep it if anyone misses it.
            pruneConstraints()
        } else {
            let closed = r.count > 1 && length(vertices[last].position - vertices[first].position) < 0.001
            guard closed ? encloses(r, count: r.count-1) : r.count >= 3 else { throw CADFailure.message("Un contorno normal necesita 3 puntos.") }
            var end = r.upperBound
            for i in r { vertices[i].construction = nil } // Closed before repairing: the closing side exists again.
            if closed {
                let gone = vertices[last].id, kept = vertices[first].id
                if vertices[last].fixed == true { vertices[first].fixed = true }
                vertices.remove(at: last)
                end -= 1
                repairReferences(afterRemoving: last, prune: false)
                if let gone, let kept {
                    constraints = constraints?.map { c in
                        var c = c
                        c.refs = c.refs.map { $0 == gone ? kept : $0 }
                        return c
                    }
                }
            }
            // Without a main contour this one takes its place, under its own name.
            if !vertices.contains(where: { $0.contour == nil }) {
                mainName = id == Self.mainContour ? nil : id
                for i in first..<end { vertices[i].contour = nil }
                let order = Array(first..<end) + Array(0..<first) + Array(end..<vertices.count)
                let moved = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
                vertices = order.map { i in
                    var v = vertices[i]
                    v.reference = v.reference.flatMap { moved[$0] }
                    return v
                }
            }
            pruneConstraints()
        }
    }

    /// Removes a whole contour or a circle.
    mutating func removeContour(_ id: UUID) {
        if let h = openingIDs?.firstIndex(of: id) { return removeOpening(h) }
        guard let r = range(of: id), !isProjected(vertex: r.lowerBound) else { return }
        if vertices[r.lowerBound].contour == nil { mainName = UUID() }
        for i in r.reversed() {
            vertices.remove(at: i)
            repairReferences(afterRemoving: i)
        }
    }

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
        mainName = old.mainName
        // A flat rewrite says which contour each point belongs to only if it leaves every one of them where it was.
        if vertices.count == old.vertices.count, vertices.allSatisfy({ $0.contour == nil && $0.construction == nil }),
           zip(vertices, old.vertices).allSatisfy({ length($0.position - $1.position) <= 0.001 }) {
            for i in vertices.indices {
                vertices[i].contour = old.vertices[i].contour
                vertices[i].construction = old.vertices[i].construction
            }
        }
        // A rewrite cannot express a spline: a side that keeps both ends keeps it. The assistant reads rounded ends.
        var splines = old.vertices.indices.filter { old.vertices[$0].spline != nil }
        for i in vertices.indices where vertices[i].spline == nil && (vertices[i].arcDegrees ?? 0) == 0 {
            guard let k = splines.firstIndex(where: { j in
                length(old.vertices[j].position - vertices[i].position) <= 0.002
                    && length(old.vertices[old.next(j)].position - vertices[next(i)].position) <= 0.002
            }) else { continue }
            let j = splines.remove(at: k)
            vertices[i].spline = old.vertices[j].spline
            vertices[i].position = old.vertices[j].position
            vertices[next(i)].position = old.vertices[old.next(j)].position
        }
        // The end of an open contour has no direction to compare, and neither has a spline back to its start.
        func aligned(_ i: Int, _ j: Int) -> Bool {
            guard hasSide(i) && old.hasSide(j) else { return hasSide(i) == old.hasSide(j) }
            if length(vector(i)) == 0 && length(old.vector(j)) == 0 { return true }
            return dot(normalize(vector(i)), normalize(old.vector(j))) > 0.7
        }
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
            let auxiliary = Set((old.constructionOpenings ?? []) + (constructionOpenings ?? []).compactMap { names[$0] })
            let kept = (openingIDs ?? []).filter(auxiliary.contains)
            constructionOpenings = kept.isEmpty ? nil : kept
        }
        constraints = constraints?.map { c in
            var c = c
            c.refs = c.refs.map { names[$0] ?? $0 }
            return c
        }
    }

    func next(_ i: Int) -> Int {
        let r = contourRange(i)
        return i+1 < r.upperBound ? i+1 : r.lowerBound
    }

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
        let previous = previous(i)
        let ref = rule == .tangent ? previous : (vertices[i].reference ?? previous)
        guard vertices.indices.contains(ref), ref != i, hasSide(ref), vertices[ref].spline == nil, vertices[i].spline == nil, length(vector(ref)) >= 0.001,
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
        try requireUnlinked([i])
        let prev = previous(i)
        guard hasSide(prev), hasSide(i), vertices.count < 128, distance >= 0.001, distance+0.001 < min(length(vector(prev)),length(vector(i))),
              vertices[prev].arcDegrees == nil, vertices[i].arcDegrees == nil,
              vertices[prev].spline == nil, vertices[i].spline == nil,
              vertices[prev].rule != .rigid, vertices[i].rule != .rigid, vertices[i].fixed != true,
              vertices[prev].lockedLength == nil, vertices[i].lockedLength == nil else {
            throw CADFailure.message("Libera el punto y las dos rectas. Usa una distancia menor que ambos lados.")
        }
        try requireFree(points: [i], sides: [prev,i])
        let point = vertices[i].position
        let a = point - normalize(vector(prev)) * distance
        let b = point + normalize(vector(i)) * distance
        let corner = vertices[i].id
        vertices[i].position = b
        insert(SketchVertex(position: a, contour: vertices[i].contour, construction: vertices[i].construction), at: i)
        pruneConstraints(lostPoints: Set([corner].compactMap { $0 }))
    }

    mutating func extendCorner(_ i: Int) throws {
        try requireUnlinked([i])
        let prev = previous(i)
        let j = next(i)
        guard contourRange(i).count > 3, [prev,i,j].allSatisfy({ hasSide($0) && vertices[$0].arcDegrees == nil && vertices[$0].spline == nil && vertices[$0].rule != .rigid && vertices[$0].lockedLength == nil && vertices[$0].fixed != true }),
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

    private static let curved = CADFailure.message("Una spline no admite reglas ni medidas de segmento.")
    private static let linked = CADFailure.message("La geometría proyectada es de solo lectura. Desvincúlala para editarla.")

    private func requireUnlinked(_ points: [Int]) throws {
        guard !points.contains(where: isProjected) else { throw Self.linked }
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
    mutating func appendVertex(_ position: SIMD2<Double>, to contour: UUID? = nil) {
        let contour = contour ?? mainID
        let r = range(of: contour)
        guard r != nil || contour == mainID, r.map({ isProjected(vertex: $0.lowerBound) }) != true else { return }
        var lost: Set<UUID> = []
        if let last = r.map({ $0.upperBound-1 }) {
            vertices[last].lockedLength = nil
            vertices[last].reference = nil
            vertices[last].rule = .free
            vertices[last].arcDegrees = nil
            vertices[last].spline = nil
            if !isOpen(last), let id = vertices[last].id { lost = [id] }
        }
        let same = r.map { vertices[$0.lowerBound] }
        insert(SketchVertex(position: position, contour: same?.contour, construction: same?.construction), at: r?.upperBound ?? 0)
        pruneConstraints(lostSides: lost)
    }

    /// One vertex alone needs a spline with two points or more: less than that would leave a contour without area.
    func canRemoveVertex(_ i: Int) -> Bool {
        let r = contourRange(i)
        guard !isProjected(vertex: i) else { return false }
        guard r.count == 2, !isOpen(i) else { return true }
        let points = r.compactMap { vertices[$0].spline?.points.count }
        return points.isEmpty || points.reduce(0, +) >= 2
    }

    /// The side before the point merges with the removed one: neither keeps its rules. If either is a spline the merged
    /// side is one, with the points of both.
    mutating func removeVertex(_ i: Int) {
        guard canRemoveVertex(i) else { return }
        let previous = previous(i)
        let merged = vertices[previous].id
        var spline: SketchSpline?
        if previous != i && hasSide(previous) && hasSide(i), let first = vertices[previous].spline ?? vertices[i].spline {
            spline = SketchSpline(interpolated: first.interpolated,
                                  points: (vertices[previous].spline?.points ?? []) + (vertices[i].spline?.points ?? []))
        }
        vertices[previous].spline = spline
        vertices[previous].lockedLength = nil
        vertices[previous].reference = nil
        vertices[previous].rule = .free
        vertices[previous].arcDegrees = nil
        if vertices[i].contour == nil && contourRange(i).count == 1 { mainName = UUID() }
        vertices.remove(at: i)
        pruneConstraints(lostSides: Set([merged].compactMap { $0 }))
        repairReferences(afterRemoving: i)
    }

    mutating func repairReferences(afterRemoving i: Int, prune: Bool = true) {
        for j in vertices.indices {
            guard let ref = vertices[j].reference else { continue }
            let moved = ref > i ? ref - 1 : ref
            if ref == i || !vertices.indices.contains(moved) || !hasSide(moved) {
                vertices[j].rule = .free
                vertices[j].reference = nil
            } else { vertices[j].reference = moved }
        }
        if prune { pruneConstraints() }
    }

    func validate() throws {
        if openings.count > 32 || openings.contains(where: { !(0.001...10000).contains($0.z) }) {
            throw CADFailure.message("Radio del hueco fuera de rango.")
        }
        let ranges = contourRanges
        guard Set(ranges.map { contourID($0.lowerBound) }).count == ranges.count,
              ranges.allSatisfy({ r in
                  let first = vertices[r.lowerBound]
                  return first.contour != mainID && (first.contour != nil || r.lowerBound == 0 && first.construction != true)
                      && vertices[r].allSatisfy { ($0.construction == true) == (first.construction == true) }
              }) else {
            throw CADFailure.message("Los contornos del boceto no son válidos.")
        }
        let normal = ranges.filter { vertices[$0.lowerBound].construction != true }
        if isPath {
            guard normal.count == 1, vertices.first?.contour == nil, (2...128).contains(normal[0].count), vertices.count <= 128,
                  bores.isEmpty, support == nil else {
                throw CADFailure.message("La trayectoria requiere de 2 a 128 puntos en un plano principal sin huecos.")
            }
        } else if vertices.count > 128 || normal.isEmpty && bores.isEmpty || normal.contains(where: { !encloses($0, count: $0.count) }) {
            throw CADFailure.message("El perfil necesita entre 3 y 128 vértices.")
        }
        for r in ranges where isOpen(r.lowerBound) {
            let end = vertices[r.upperBound-1]
            guard end.rule == .free, end.arcDegrees == nil, end.spline == nil, end.lockedLength == nil else {
                throw CADFailure.message("El último punto de un recorrido abierto no tiene segmento.")
            }
        }
        try checkSplines()
        try checkConstraintsHold()
        for i in vertices.indices where hasSide(i) {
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
        try requireUnlinked([i])
        // Lengths, relative rules and constraints need the solver. Plain rules move as connected groups.
        if anchor == nil, constraints?.isEmpty == false || vertices.contains(where: { $0.rule.relative || $0.lockedLength != nil }) {
            guard vertices[i].fixed != true,
                  constraints?.contains(where: { $0.kind == .fixed && $0.refs.first == vertices[i].id }) != true else {
                throw CADFailure.message("P\(i+1) está fijo. Libéralo para moverlo.")
            }
            try resolve(drag: (2*i, point))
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
                let previous = previous(j)
                if vertices[j].rule.links(axis) && hasSide(j) { stack.append(next(j)) }
                if previous != anchor && vertices[previous].rule.links(axis) && hasSide(previous) { stack.append(previous) }
            }
        }
        guard result.allSatisfy({ abs($0.position.x) <= 10000 && abs($0.position.y) <= 10000 }) else {
            throw CADFailure.message("Coordenadas fuera de rango.")
        }
        vertices = result
    }

    mutating func orient(_ i: Int, degrees: Double) throws {
        try requireUnlinked([i])
        guard vertices[i].spline == nil else { throw Self.curved }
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
        try requireUnlinked([i])
        guard vertices[i].spline == nil else { throw Self.curved }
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
                let sides = contourRange(i).filter { hasSide($0) && vertices[$0].spline == nil }
                guard sides.count > 1, let at = sides.firstIndex(of: i) else { throw CADFailure.message("Añade otro segmento como referencia.") }
                vertices[i].reference = sides[(at + sides.count - (rule == .parallel && sides.count > 3 ? 2 : 1)) % sides.count]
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

extension PolygonSketch {
    /// The engine's nesting of `loops` and then `bores`. Throws if boundaries cross, touch or coincide.
    func regionParents() throws -> [Int] {
        let list = loops, holes = bores
        var parents = [Int32](repeating: -1, count: list.count + holes.count), error = FXError()
        let ok = Self.withEngineLoops(list.map(\.points), list.map(\.splines)) { spans in
            fx_regions(plane.rawValue, spans, spans.count, holes, holes.count, &parents, &error)
        }
        guard ok != 0 else { throw Kernel.failure(&error) }
        return parents.map(Int.init)
    }
}
