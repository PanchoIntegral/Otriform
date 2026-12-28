import Foundation
import simd

extension Operation {
    /// The body this operation puts somewhere else without changing its shape.
    var moved: UUID? {
        switch self {
        case .transform(let id, let motion) where !motion.copy: id
        case .mate(_, let id, _, _), .joint(_, let id, _), .transmission(_, let id, _): id
        default: nil
        }
    }

    /// The body with the same shape this one comes from.
    var repeated: UUID? { copied ?? moved }

    fileprivate var isTransform: Bool { if case .transform = self { true } else { false } }

    /// The second body a combination uses up.
    var tool: UUID? {
        switch self {
        case .pattern(_, let id, _), .fuse(_, let id), .common(_, let id), .cut(_, let id): id
        default: nil
        }
    }

    func replacing(_ old: UUID, with new: UUID) throws -> Operation {
        guard inputs.contains(old) else { return self }
        let json = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
            .replacingOccurrences(of: old.uuidString, with: new.uuidString)
        var result = try JSONDecoder().decode(Operation.self, from: Data(json.utf8))
        // The names in a reference say which step made each face, and that does not change with the body.
        result.selection?.faceReference = selection?.faceReference
        result.selection?.edgeReference = selection?.edgeReference
        return result
    }

    /// The same operation on the body that `motion` took to where this one works. `tool` is what the tool body becomes.
    /// Nil when it cannot be written exactly.
    fileprivate func undoing(_ motion: Placement?, tool replacement: UUID) throws -> Operation? {
        switch self {
        // Faces and edges keep their numbers in every copy, reflected ones included.
        case .detail, .press: return self
        case .hole(let id, let plane, let u, let v, let diameter):
            guard let motion else { return nil }
            let axis = motion.undone(plane.normal, direction: true)
            guard let next = Plane.allCases.first(where: { abs(dot($0.normal, axis)) > 1 - 1e-9 }) else { return nil }
            let center = next.coordinates(motion.undone(plane.point(u, v)))
            return .hole(id, next, center.x, center.y, diameter)
        case .drill(let id, var pattern):
            guard let motion, dot(motion.undone(pattern.plane.normal, direction: true), pattern.plane.normal) > 1 - 1e-9 else { return nil }
            let center = pattern.plane.coordinates(motion.undone(pattern.plane.point(pattern.u, pattern.v)))
            pattern.u = center.x
            pattern.v = center.y
            // Seen on XZ, a positive turn around Y goes clockwise.
            let turn = motion.turns ? motion.degrees * (pattern.plane == .xz ? -1 : 1) : 0
            if pattern.layout == .ring {
                pattern.angle -= turn
            } else {
                let quarters = (turn / 90).rounded()
                guard abs(turn - quarters * 90) < 1e-9 else { return nil }
                let total = (((pattern.quarters ?? 0) + Int(quarters.truncatingRemainder(dividingBy: 4))) % 4 + 4) % 4
                pattern.quarters = total == 0 ? nil : total
                if quarters.truncatingRemainder(dividingBy: 2) != 0 {
                    swap(&pattern.columns, &pattern.rows)
                    swap(&pattern.pitchU, &pattern.pitchV)
                }
            }
            return .drill(id, pattern)
        // The axes of a sketch on a face follow the world, not the body.
        case .relief: return motion?.turns == false ? self : nil
        case .cut(let id, _): return motion == nil ? nil : .cut(id, replacement)
        case .fuse(let id, _): return motion == nil ? nil : .fuse(id, replacement)
        case .common(let id, _): return motion == nil ? nil : .common(id, replacement)
        case .pattern(let id, _, var pattern):
            guard let motion, !motion.turns else { return nil }
            pattern.step.pivot = pattern.step.pivot.map { motion.undone($0) }
            return .pattern(id, replacement, pattern)
        default: return nil
        }
    }
}

private extension Plane {
    var normal: SIMD3<Double> { self == .xy ? [0, 0, 1] : self == .xz ? [0, 1, 0] : [1, 0, 0] }
    func point(_ u: Double, _ v: Double) -> SIMD3<Double> { self == .xy ? [u, v, 0] : self == .xz ? [u, 0, v] : [0, u, v] }
    func coordinates(_ p: SIMD3<Double>) -> SIMD2<Double> { self == .xy ? [p.x, p.y] : self == .xz ? [p.x, p.z] : [p.y, p.z] }
}

/// These need the pivot written down, unless nothing turns.
private extension Placement {
    var turns: Bool { degrees.remainder(dividingBy: 360) != 0 }
    var shift: SIMD3<Double> { [x, y, z] }

    func undone(_ p: SIMD3<Double>, direction: Bool = false) -> SIMD3<Double> {
        var line = SIMD3<Double>.zero
        line[Int(axis.index)] = 1
        let back = simd_quatd(angle: -degrees.remainder(dividingBy: 360) * .pi / 180, axis: line)
        if direction { return back.act(p) }
        let center = pivot ?? .zero
        return back.act(p - center - shift) + center
    }

    var inverse: Placement {
        Placement(x: -x, y: -y, z: -z, axis: axis, degrees: -degrees, pivot: pivot.map { $0 + shift })
    }
}

extension Project {
    /// The body whose shape this step changes, or nil when it creates, moves or repeats one.
    func reshaped(by feature: Feature) -> UUID? {
        switch feature.operation {
        case .relief(let sketch, _, _): features.first { $0.id == sketch }?.operation.base
        case .polygon: nil
        default: feature.operation.repeated == nil ? feature.operation.base : nil
        }
    }

    /// Every piece equal to the one `id` changed gets the change as well. With `piece`, the body that now stands where the work was being done.
    func updatingCopies(of id: UUID) throws -> (project: Project, piece: UUID) {
        var centers: ((UUID) throws -> SIMD3<Double>)?
        return try updatingCopies(of: id) { body in
            if centers == nil { centers = try Kernel.centers(self) }
            return try centers!(body)
        }
    }

    /// Whether this can be done never depends on `center`, so any point serves to find out.
    ///
    /// The step moves to the body all the equal pieces come from, and they repeat its result.
    func updatingCopies(of id: UUID, center: (UUID) throws -> SIMD3<Double>) throws -> (project: Project, piece: UUID) {
        guard features.count <= 512 else { throw CADFailure.message("El documento supera 512 operaciones.") }
        let old = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { $1 }), roots = originals
        guard let step = old[id], let piece = reshaped(by: step) else {
            throw CADFailure.message("Este paso no cambia la forma de una pieza.")
        }
        var consumers: [UUID: [Feature]] = [:]
        for feature in features where feature.id != id { for body in consumed(by: feature) { consumers[body, default: []].append(feature) } }
        func path(_ body: UUID) -> [UUID] { Array(sequence(first: body) { old[$0]?.operation.repeated }) }
        let pieces = features.filter { roots[$0.id] == roots[piece] && consumers[$0.id] == nil }.map(\.id)
        guard pieces.count > 1, pieces.contains(piece) else { throw CADFailure.message("No hay otras piezas iguales que cambiar.") }
        let paths = pieces.map(path)
        guard let source = path(piece).first(where: { body in paths.allSatisfy { $0.contains(body) } }) else {
            throw CADFailure.message("No hay otras piezas iguales que cambiar.")
        }

        // Below the source, the way to every equal piece must change and the way to those already changed on their own must not.
        func below(_ bodies: [UUID]) -> Set<UUID> {
            Set(bodies.map(path).filter { $0.contains(source) }.flatMap { $0.prefix { $0 != source } })
        }
        let changed = Set(features.map(\.id).filter { consumers[$0]?.contains { $0.operation.repeated == nil } == true })
        let updated = below(pieces), kept = below(Array(changed))

        var next = self
        // What was already built on the step stays with the piece it was made on.
        if piece != source {
            for i in next.features.indices { next.features[i].operation = try next.features[i].operation.replacing(id, with: piece) }
        }
        // A turn around the center of a body must not follow that center when the change moves it.
        for i in next.features.indices where updated.contains(next.features[i].id) {
            if case .transform(let body, var motion) = next.features[i].operation, motion.turns, motion.pivot == nil {
                motion.pivot = try center(body)
                next.features[i].operation = .transform(body, motion)
            }
        }
        let steps = Dictionary(next.features.map { ($0.id, $0.operation) }, uniquingKeysWith: { $1 })

        // A body on both ways gets a twin, and each one goes on from its own side.
        var after = [source: id], before = [source: source]
        for feature in next.features where updated.contains(feature.id) || kept.contains(feature.id) {
            var twin: UUID?
            if updated.contains(feature.id), kept.contains(feature.id) {
                var other = feature
                other.id = UUID()
                next.features.insert(other, at: next.features.firstIndex { $0.id == feature.id }! + 1)
                twin = other.id
            }
            if updated.contains(feature.id) { after[feature.id] = changed.contains(feature.id) ? twin ?? feature.id : feature.id }
            if kept.contains(feature.id) { before[feature.id] = changed.contains(feature.id) ? feature.id : twin ?? feature.id }
            let parent = feature.operation.repeated!
            for (side, own) in [(after, after[feature.id]), (before, before[feature.id])] {
                guard let i = next.features.firstIndex(where: { $0.id == own }), let from = side[parent] else { continue }
                next.features[i].operation = try feature.operation.replacing(parent, with: from)
            }
        }
        // Something else already takes the source, so the change needs one of its own.
        var target = source
        if changed.contains(source) || next.features.contains(where: { $0.operation.moved == source }) {
            let twin = Feature(operation: .transform(source, Placement(copy: true)))
            next.features.insert(twin, at: next.features.firstIndex { $0.id == source }! + 1)
            target = twin.id
        }

        // Written for the source, wherever the piece being edited stands.
        var operation = step.operation, tools: [Feature] = []
        for link in path(piece).prefix(while: { $0 != source }) {
            var motion: Placement?
            switch steps[link] {
            case .transform(_, let placement): motion = placement
            case .mate(_, let body, _, _):
                let shift = try center(link) - center(body)
                motion = Placement(x: shift.x, y: shift.y, z: shift.z)
            default: break
            }
            let tool = UUID()
            guard let undone = try operation.undoing(motion, tool: tool) else {
                let name = !pieces.contains(source) ? nil : sequence(first: source) { old[$0]?.operation.base }.lazy.compactMap { old[$0]?.name }.first
                throw CADFailure.message("Esta pieza está girada, reflejada o articulada respecto a las demás y el paso no se les puede trasladar. Para cambiarlas todas, hazlo en \(name.map { "«\($0)»" } ?? "una que no lo esté").")
            }
            if let used = operation.tool, let motion { tools.append(Feature(id: tool, operation: .transform(used, motion.inverse))) }
            operation = undone
        }
        for i in next.features.indices {
            let feature = next.features[i]
            if feature.id == id {
                next.features[i].operation = try operation.replacing(piece, with: target)
            } else if case .relief(let sketch, _, _) = operation, feature.id == sketch {
                next.features[i].operation = try feature.operation.replacing(piece, with: target)
            }
        }
        next.features.insert(contentsOf: tools, at: next.features.firstIndex { $0.id == id }!)

        let sides = Set(after.values).union(before.values)
        if target == source {
            // Whatever rested on the source goes on resting on it, unless the change needs that.
            let needed = next.ancestors(of: id)
            for i in next.features.indices where !sides.contains(next.features[i].id) && !needed.contains(next.features[i].id) {
                if case .polygon = next.features[i].operation { continue }
                next.features[i].operation = try next.features[i].operation.replacing(source, with: id)
            }
        }
        // Bodies that were not in view stay out of it: the last piece that comes from each takes it along.
        let used = Set(next.features.flatMap(next.consumed))
        for host in sides where host != source && !used.contains(host) && !pieces.contains(host == id ? source : host) {
            guard let last = next.features.lastIndex(where: { sides.contains($0.id) && $0.operation.copied == host && $0.operation.isTransform }),
                  case .transform(let from, var motion) = next.features[last].operation else {
                throw CADFailure.message("Una de estas piezas ya cambió por su cuenta y las demás son su reflejo.")
            }
            motion.copy = false
            next.features[last].operation = .transform(from, motion)
        }
        try next.sort()
        return (next, piece == source ? id : piece)
    }

    /// The bodies a step takes out of the design.
    private func consumed(by feature: Feature) -> [UUID] {
        let operation = feature.operation
        if operation.copied != nil { return [] }
        return [operation.moved ?? reshaped(by: feature), operation.tool].compactMap { $0 }
    }

    func ancestors(of id: UUID) -> Set<UUID> {
        let inputs = Dictionary(features.map { ($0.id, $0.operation.inputs) }, uniquingKeysWith: { $1 })
        var found: Set<UUID> = [], pending = inputs[id] ?? []
        while let next = pending.popLast() { if found.insert(next).inserted { pending += inputs[next] ?? [] } }
        return found
    }

    /// Puts every step after what it uses and before what takes that away, moving as few as possible.
    private mutating func sort() throws {
        var users: [UUID: Set<UUID>] = [:], earlier: [UUID: Set<UUID>] = [:]
        for feature in features {
            earlier[feature.id] = Set(feature.operation.inputs + consumed(by: feature))
            for body in earlier[feature.id]! { users[body, default: []].insert(feature.id) }
        }
        for feature in features {
            for body in consumed(by: feature) { earlier[feature.id]!.formUnion(users[body]!.subtracting([feature.id])) }
        }
        var pending = features, done: Set<UUID> = []
        features = []
        while let i = pending.firstIndex(where: { earlier[$0.id]!.isSubset(of: done) }) {
            done.insert(pending[i].id)
            features.append(pending.remove(at: i))
        }
        guard pending.isEmpty else {
            throw CADFailure.message("Este paso usa un cuerpo que depende de una de las piezas iguales, así que no se puede repetir en ellas.")
        }
    }
}
