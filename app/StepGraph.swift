import Foundation

/// What each step of a project needs and who needs it. It is worked out from the steps and never saved.
///
/// The result of a step is its shape with the names, turns and mesh, its motion, what the body looks like and is made of, its stop,
/// and its operation with fresh numbers. All of this decides it:
/// - The step itself: operation, finish, material and title, which goes into messages. Also the names of the points and openings
///   of a profile, which give names to the faces and do not count when comparing two profiles.
/// - Its `inputs`, with all of their result: a sketch, the support of a face, the bodies a sketch projects, both wheels or parts of an assembly, and the
///   finish, material, orientation and stop that pass from a body to the next.
/// - Which body it takes out of the design, as in `consumed`. The steps that use that body later fail then, even if this one stopped.
/// - The order of the steps, only through the two above. The place in the list on its own changes nothing.
///
/// Not here, since it is about the whole project and has to be checked every time: version, units, number of steps, repeated
/// identifiers, numbers without a reference, and that no wheel drives two trains or stays in view without the one that drives it.
struct StepGraph {
    private let place: [UUID: Int]
    /// Steps each one was built from, base first.
    let inputs: [UUID: [UUID]]
    /// Bodies each step takes out of the design.
    let consumed: [UUID: [UUID]]
    /// Steps that use or take out each one, in order.
    let users: [UUID: [UUID]]

    /// The explicitly suppressed ancestor that keeps each inactive step out of the model.
    let suppressedBy: [UUID: UUID]

    init(_ project: Project) {
        let features = project.features
        let steps = Dictionary(features.map { ($0.id, $0.operation) }, uniquingKeysWith: { $1 })
        var consumed: [UUID: [UUID]] = [:], users: [UUID: [UUID]] = [:]
        var suppressed: [UUID: UUID] = [:]
        for feature in features {
            let operation = feature.operation
            if feature.suppressed == true {
                suppressed[feature.id] = feature.id
            } else if let cause = operation.inputs.lazy.compactMap({ suppressed[$0] }).first {
                suppressed[feature.id] = cause
            }
            let used = operation.copied != nil ? [] : [operation.moved ?? operation.reshaped { steps[$0] }, operation.tool].compactMap { $0 }
            consumed[feature.id] = used
            for id in Set(operation.inputs + used) { users[id, default: []].append(feature.id) }
        }
        place = Dictionary(features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { $1 })
        inputs = steps.mapValues(\.inputs)
        suppressedBy = suppressed
        self.consumed = consumed
        self.users = users
    }

    func ancestors(of id: UUID) -> Set<UUID> { Self.closure([id]) { inputs[$0] ?? [] } }

    /// Steps whose result can be another one when that of `id` is.
    func dependents(of id: UUID) -> [UUID] {
        // Whoever comes later for a body depends on it still being there.
        let later = consumed[id, default: []].flatMap { users[$0]! }.filter { place[$0]! > place[id]! }
        return users[id, default: []] + later
    }

    /// Everything reached from `ids`, which are only included when something leads back to them.
    fileprivate static func closure(_ ids: some Sequence<UUID>, _ next: (UUID) -> [UUID]) -> Set<UUID> {
        var found: Set<UUID> = [], pending = Array(ids)
        while let id = pending.popLast() {
            for other in next(id) where found.insert(other).inserted { pending.append(other) }
        }
        return found
    }

    /// Every step must come after the ones it was built from.
    func check(_ features: [Feature]) throws {
        for feature in features {
            for input in inputs[feature.id]! where place[input].map({ $0 >= place[feature.id]! }) ?? true {
                guard let i = place[input] else { throw CADFailure.message("\(feature.title) · Falta el paso del que parte.") }
                let before = ancestors(of: feature.id)
                guard before.contains(feature.id) else {
                    throw CADFailure.message("\(feature.title) · Usa «\(features[i].title)», que va después en el historial.")
                }
                let loop = features.filter { before.contains($0.id) && ancestors(of: $0.id).contains(feature.id) }.map { "«\($0.title)»" }
                throw CADFailure.message(loop.count == 1 ? "\(feature.title) · Este paso depende de sí mismo."
                                         : "Estos pasos dependen unos de otros: \(loop.joined(separator: ", ")).")
            }
        }
    }
}

private extension Operation {
    /// Points and openings can get another name and still be equal.
    var names: [UUID?] {
        guard case .polygon(let profile) = self else { return [] }
        return profile.vertices.map(\.id) + (profile.openingIDs ?? [])
    }
}

extension Operation {
    /// The body whose shape this changes, or nil when it creates, moves or repeats one.
    func reshaped(_ step: (UUID) -> Operation?) -> UUID? {
        switch self {
        case .relief(let sketch, _, _): step(sketch)?.base
        case .polygon: nil
        default: repeated == nil ? base : nil
        }
    }
}

extension Project {
    /// The body whose shape this step changes, or nil when it creates, moves or repeats one.
    func reshaped(by feature: Feature) -> UUID? {
        feature.operation.reshaped { id in features.first { $0.id == id }?.operation }
    }

    /// The steps to work out again after `ids` change, these included, in order.
    func affected(by ids: Set<UUID>) -> [UUID] { affected(by: ids, in: [StepGraph(self)]) }

    /// The steps whose result can differ from the one in `old`, in order. Those that are gone are not listed.
    func affected(since old: Project) -> [UUID] {
        let before = Dictionary(old.features.map { ($0.id, $0) }, uniquingKeysWith: { $1 }), now = Set(features.map(\.id))
        var changed = Set(before.keys).subtracting(now)
        for feature in features {
            guard let other = before[feature.id], feature.operation == other.operation, feature.operation.names == other.operation.names,
                  feature.suppressed == other.suppressed, feature.regions == other.regions, feature.finish == other.finish, feature.material == other.material, feature.title == other.title else {
                changed.insert(feature.id)
                continue
            }
        }
        // Between the first and the last one out of place, any of them may be the one that moved.
        let was = old.features.map(\.id).filter(now.contains), order = features.map(\.id).filter { before[$0] != nil }
        let moved = zip(was, order).enumerated().filter { $1.0 != $1.1 }.map(\.offset)
        if let first = moved.first, let last = moved.last { changed.formUnion(order[first...last]) }
        // What a step no longer uses still needs the old way.
        return affected(by: changed, in: [StepGraph(old), StepGraph(self)])
    }

    private func affected(by ids: Set<UUID>, in graphs: [StepGraph]) -> [UUID] {
        guard !ids.isEmpty else { return [] }
        let found = ids.union(StepGraph.closure(ids) { id in graphs.flatMap { $0.dependents(of: id) } })
        return features.map(\.id).filter(found.contains)
    }
}
