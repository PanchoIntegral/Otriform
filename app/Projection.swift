import Foundation
import simd

// Associative projections (phase 28, task 28.12). The kernel side, which needs shapes, is in Model.swift.

/// What to project of a body, with the one-based number the viewport shows now.
enum ProjectionSource: Equatable {
    case edge(UInt32)
    /// The whole boundary of a face.
    case face(UInt32)
}

/// What the engine answers, as the sketch writes it: a closed chain repeats its first point.
struct ProjectedCurves {
    struct Chain {
        var points: [SIMD2<Double>]
        /// Of the side that begins at each point, in degrees. Nil for a straight one and for the last point.
        var arcs: [Double?]
        /// What each point of the engine comes from: a closed chain has one less than `points`.
        var keys: [[ProjectionTag]]
    }
    var chains: [Chain]
    var circles: [SIMD3<Double>]
    var circleKeys: [[ProjectionTag]]

    /// The same rows with other numbers for the edges, sorted. Nil if `number` does not know one of them.
    func renumbered(_ number: (Int) -> Int?) -> ProjectedCurves? {
        var unknown = false
        func map(_ key: [ProjectionTag]) -> [ProjectionTag] {
            key.map { tag in
                guard let edge = number(tag.edge) else { unknown = true; return tag }
                return ProjectionTag(edge: edge, role: tag.role)
            }.sorted { ($0.edge, $0.role) < ($1.edge, $1.role) }
        }
        var result = self
        for i in chains.indices { result.chains[i].keys = chains[i].keys.map(map) }
        result.circleKeys = circleKeys.map(map)
        return unknown ? nil : result
    }
}

private func closed(_ points: [SIMD2<Double>]) -> Bool { points.count > 2 && length(points[0] - points[points.count-1]) < 0.001 }

private extension ProjectedCurves.Chain {
    /// This chain starting and going as `wanted` says, or nil if it is not that one.
    func matching(_ wanted: [[ProjectionTag]]) -> ProjectedCurves.Chain? {
        let n = keys.count, loop = points.count > n
        guard wanted.count == n else { return nil }
        if loop {
            guard let start = (0..<n).first(where: { r in (0..<n).allSatisfy { keys[($0+r) % n] == wanted[$0] } }) else { return nil }
            var result = self
            for i in 0..<n { (result.points[i], result.arcs[i], result.keys[i]) = (points[(i+start) % n], arcs[(i+start) % n], keys[(i+start) % n]) }
            result.points[n] = result.points[0]
            return result
        }
        if keys == wanted { return self }
        // Only straight ends: turning an arc round would move it to the other side.
        guard keys.reversed() == wanted, arcs.allSatisfy({ $0 == nil }) else { return nil }
        return ProjectedCurves.Chain(points: points.reversed(), arcs: arcs, keys: wanted)
    }
}

extension PolygonSketch {
    static let maxProjections = 128

    private var projected: Set<UUID> { Set((projections ?? []).flatMap(\.entities)) }

    func isProjected(vertex i: Int) -> Bool {
        projections != nil && vertices[i].contour.map(projected.contains) == true
    }

    /// Contours, points (a side is named by its first point) and circles that cannot be edited while they are linked.
    var readOnlyIDs: Set<UUID> {
        let owned = projected
        guard !owned.isEmpty else { return [] }
        return owned.union(vertices.filter { $0.contour.map(owned.contains) == true }.compactMap(\.id))
    }

    /// What a document may say in its projections, whoever wrote it.
    func checkProjections() throws {
        guard let projections else { return }
        let entities = projections.flatMap(\.entities)
        guard projections.count <= Self.maxProjections, Set(projections.map(\.id)).count == projections.count,
              projections.allSatisfy({ p in
                  (p.edge == nil) != (p.face == nil) && p.keys.count == p.entities.count && p.sources.count <= 512
                      && p.keys.joined().joined().allSatisfy { p.sources.indices.contains($0.edge) }
              }), Set(entities).count == entities.count,
              !entities.contains(mainID) else {
            throw CADFailure.message("Las proyecciones del boceto no son válidas.")
        }
    }

    /// Removes the link and leaves the geometry, which can then be edited. A closed chain stays closed.
    mutating func unlinkProjection(_ id: UUID) {
        guard let entry = projections?.first(where: { $0.id == id }) else { return }
        for contour in entry.entities {
            let own = vertices.filter { $0.contour == contour }
            guard closed(own.map(\.position)), let first = own.first?.id, let last = own.last?.id,
                  (constraints?.count ?? 0) < Self.maxConstraints else { continue }
            constraints = (constraints ?? []) + [SketchConstraint(kind: .coincident, refs: [first, last])]
        }
        projections?.removeAll { $0.id == id }
        if projections?.isEmpty == true { projections = nil }
    }

    /// Adds the curves as construction geometry and returns the names of their contours and circles.
    mutating func write(_ curves: ProjectedCurves) throws -> [UUID] {
        var written: [UUID] = []
        for chain in curves.chains {
            let id = try addContour(chain.points, construction: true)
            let start = vertices.count - chain.points.count
            for (k, arc) in chain.arcs.enumerated() { vertices[start+k].arcDegrees = arc }
            written.append(id)
        }
        for circle in curves.circles {
            written.append(try addCircle(SIMD2(circle.x, circle.y), radius: circle.z, construction: true))
        }
        return written
    }

    /// `curves`, in the terms of the projection, in the order of its entities. A chain may come starting at another point,
    /// and an open one the other way round. Nil when some entity cannot be told for certain.
    func aligned(_ curves: ProjectedCurves, to projection: SketchProjection) -> ProjectedCurves? {
        let holes = openingIDs ?? []
        var chains = Array(curves.chains.indices), circles = Array(curves.circles.indices)
        var result = ProjectedCurves(chains: [], circles: [], circleKeys: [])
        guard projection.keys.count == projection.entities.count else { return nil }
        for (entity, keys) in zip(projection.entities, projection.keys) {
            if holes.contains(entity) {
                let found = circles.filter { keys == [curves.circleKeys[$0]] }
                guard found.count == 1 else { return nil }
                circles.removeAll { $0 == found[0] }
                result.circles.append(curves.circles[found[0]])
                result.circleKeys.append(curves.circleKeys[found[0]])
                continue
            }
            let found = chains.compactMap { c in curves.chains[c].matching(keys).map { (c, $0) } }
            guard found.count == 1 else { return nil }
            chains.removeAll { $0 == found[0].0 }
            result.chains.append(found[0].1)
        }
        return chains.isEmpty && circles.isEmpty ? result : nil
    }

    /// The sketch with `entities` where `curves` says, without solving. Nil when they are no longer the same kind of geometry:
    /// another number of chains, points or circles, a chain that opened or closed, or a side that became or stopped being an arc.
    func replacing(_ entities: [UUID], with curves: ProjectedCurves) -> PolygonSketch? {
        var result = self
        let holes = openingIDs ?? []
        let contours = entities.filter { !holes.contains($0) }, circles = entities.filter(holes.contains)
        guard contours.count == curves.chains.count, circles.count == curves.circles.count else { return nil }
        for (id, chain) in zip(contours, curves.chains) {
            let own = vertices.indices.filter { vertices[$0].contour == id }
            guard own.count == chain.points.count, own.allSatisfy({ vertices[$0].construction == true }),
                  closed(own.map { vertices[$0].position }) == closed(chain.points),
                  zip(own, chain.arcs).allSatisfy({ (vertices[$0].arcDegrees == nil) == ($1 == nil) }) else { return nil }
            for (k, i) in own.enumerated() {
                // Rounding noise must not move a geometry that was already right.
                if length(vertices[i].position - chain.points[k]) > 1e-8 { result.vertices[i].position = chain.points[k] }
                if abs((vertices[i].arcDegrees ?? 0) - (chain.arcs[k] ?? 0)) > 1e-8 { result.vertices[i].arcDegrees = chain.arcs[k] }
            }
        }
        var list = openings
        for (id, circle) in zip(circles, curves.circles) {
            guard let i = holes.firstIndex(of: id), constructionOpenings?.contains(id) == true else { return nil }
            if length(list[i] - circle) > 1e-8 { list[i] = circle }
        }
        result.place(list)
        return result
    }

    /// Moves to `target`, which differs in projected geometry only, and solves the constraints with it held.
    ///
    /// In small steps, so that what was on one side of an edge stays on that side.
    // shortcut: 16 steps; a jump of more than 16 times a distance can still end on the other side.
    mutating func follow(_ target: PolygonSketch) throws {
        guard target != self else { return }
        let start = self, steps = 16
        for k in 1...steps {
            let t = Double(k) / Double(steps)
            for i in vertices.indices where target.isProjected(vertex: i) {
                let to = target.vertices[i]
                vertices[i].position = k == steps ? to.position : simd_mix(start.vertices[i].position, to.position, SIMD2(t, t))
                let was = start.vertices[i].arcDegrees ?? 0
                vertices[i].arcDegrees = to.arcDegrees.map { k == steps ? $0 : was + ($0 - was) * t }
            }
            let owned = projected
            place(openings.indices.map { i in
                guard openingIDs.map({ owned.contains($0[i]) }) == true else { return openings[i] }
                let to = target.openings[i]
                return k == steps ? to : start.openings[i] + (to - start.openings[i]) * t
            })
            try solveRelations()
        }
    }

    /// For a profile written again from scratch, after `keepIDs` and `keepsContours`: the projections stay, or it is refused.
    mutating func keepProjections(of old: PolygonSketch) throws {
        guard old.projections != nil else { return }
        let lost = CADFailure.message("El perfil nuevo cambia o elimina geometría proyectada, que es de solo lectura. Envíala sin cambios, o pide al usuario que la desvincule.")
        let owned = old.readOnlyIDs
        for was in old.vertices where was.id.map(owned.contains) == true {
            guard let i = vertices.firstIndex(where: { $0.id == was.id }), length(vertices[i].position - was.position) <= 0.002,
                  abs((vertices[i].arcDegrees ?? 0) - (was.arcDegrees ?? 0)) <= 0.01 else { throw lost }
            vertices[i] = was
        }
        var list = openings
        for (j, id) in (old.openingIDs ?? []).enumerated() where owned.contains(id) {
            guard let i = openingIDs?.firstIndex(of: id), length(list[i] - old.openings[j]) <= 0.002 else { throw lost }
            list[i] = old.openings[j]
        }
        place(list)
        projections = old.projections
    }
}

extension Operation {
    /// Bodies a sketch only reads to project them.
    var projected: [UUID] {
        guard case .polygon(let profile) = self else { return [] }
        return (profile.projections ?? []).map(\.body)
    }

    /// The inputs a step works on or with, without the ones it only reads.
    var worked: [UUID] {
        guard case .polygon(let profile) = self else { return inputs }
        return profile.support.map { [$0.body] } ?? []
    }
}

/// The API for the editor. All of it but `readOnlyIDs`, `isProjected` and `unlinkProjection` calculates the project,
/// so call it in `Kernel.queue`.
extension Project {
    /// A source has to be an earlier step than the sketch. `feature` may be a new sketch that the project does not have yet.
    func checkSource(_ body: UUID, of feature: UUID) throws {
        guard let source = features.firstIndex(where: { $0.id == body }) else {
            throw CADFailure.message("El cuerpo que se proyecta no existe.")
        }
        if let own = features.firstIndex(where: { $0.id == feature }), source >= own {
            throw CADFailure.message("Solo se puede proyectar un cuerpo anterior al boceto en el historial.")
        }
    }

    /// The sketch with the projection of a face outline or an edge of `body`, numbered as the viewport shows it now.
    /// With `replacing`, that projection takes the new source; its entities keep their names when the geometry is of the same kind.
    func projecting(_ source: ProjectionSource, of body: UUID, into sketch: PolygonSketch, at feature: UUID,
                    replacing: UUID? = nil) throws -> PolygonSketch {
        try Kernel.projecting(self, source, of: body, into: sketch, at: feature, replacing: replacing)
    }

    /// The projections that do not resolve now, by `SketchProjection.id`, and why. The others are linked.
    func projectionProblems(_ sketch: PolygonSketch) throws -> [UUID: StepStop] {
        try Kernel.projectionProblems(self, sketch)
    }
}
