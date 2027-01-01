import CryptoKit
import Foundation
import OtriformEngine
import simd

// Contract of phase 27, see README-INTEGRACION.md. Agent B owns this file.

/// Identifies a face in every regeneration, whatever number Open CASCADE gives it.
/// `step` created the face and `key` says which of its faces it is. Never holds a number of the current revision.
struct FaceName: Codable, Hashable {
    let step: UUID
    let key: String
}

/// A face as the user picked it.
struct FaceReference: Codable, Hashable {
    /// More than one when a union merged several faces. One in common is enough to be a candidate.
    var names: Set<FaceName>
    /// How many faces of the body shared these names when it was picked.
    var parts: Int
    /// Names of the faces around it. They decide when `parts` or the candidates now are more than one.
    var neighbors: Set<FaceName>
    var twin: Twin?
}

/// An edge, as the faces that meet in it.
struct EdgeReference: Codable, Hashable {
    /// One entry for each side. Both are equal in the seam of a cylinder.
    var sides: [Set<FaceName>]
    var parts: Int
    /// Names of the other faces that touch its ends.
    var ends: Set<FaceName>
    var twin: Twin?
}

/// What the second measure of a detail is told apart by.
enum Anchoring: Equatable { case ends, faces }

/// The starting end of an edge, or its face A, and the other one: the faces around each end, or each face itself.
struct EdgeAnchor: Codable, Hashable {
    var first: Set<FaceName>
    var second: Set<FaceName>
    var twin: Twin?
}

/// Only for what names could not tell apart when it was picked, such as both rims of a hole across a cylinder.
/// The number holds while `body`, a digest of the names, edges, vertices and orientation of the whole body, stays the same.
struct Twin: Codable, Hashable {
    let number: UInt32
    let body: String
}

/// Only `.found` lets the operation continue. The number is one-based and only valid for the shape it was resolved on.
enum Resolution: Equatable {
    case found(UInt32)
    case lost
    case ambiguous(Int)
}

// Documents are saved with sorted keys. Sorted names keep the file the same as well, since the order of a set is random.
extension FaceReference {
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(sorted(names), forKey: .names)
        try values.encode(parts, forKey: .parts)
        try values.encode(sorted(neighbors), forKey: .neighbors)
        try values.encodeIfPresent(twin, forKey: .twin)
    }
}

extension EdgeReference {
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(sides.map(sorted), forKey: .sides)
        try values.encode(parts, forKey: .parts)
        try values.encode(sorted(ends), forKey: .ends)
        try values.encodeIfPresent(twin, forKey: .twin)
    }
}

extension EdgeAnchor {
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(sorted(first), forKey: .first)
        try values.encode(sorted(second), forKey: .second)
        try values.encodeIfPresent(twin, forKey: .twin)
    }
}

private func sorted(_ names: Set<FaceName>) -> [FaceName] {
    names.map { ($0.text, $0) }.sorted { $0.0 < $1.0 }.map(\.1)
}

private extension FaceName {
    var text: String { "\(step.uuidString)/\(key)" }
}

/// Always 16 characters, and the same in every run, unlike `Hasher`.
func digest(_ parts: [String]) -> String {
    Data(SHA256.hash(data: Data(parts.joined(separator: "|").utf8)).prefix(12)).base64EncodedString()
}

extension UUID {
    init(derivedFrom text: String) {
        self = SHA256.hash(data: Data(text.utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

/// The names of each face of a body. Face n is at n - 1.
typealias FaceNames = [Set<FaceName>]

/// Names the faces that one engine call returned. `rows` come from `fx_origins` and `index` tells apart the calls a step repeats.
///
/// What the tool brings is renamed, so a body joined to its own copy does not repeat names. `role` says what a role means where
/// its number depends on how many points a profile has.
func faceNames(_ rows: some Sequence<FXOrigin>, base: FaceNames = [], tool: FaceNames = [],
               step: UUID, index: Int? = nil, role: (UInt32) -> String = { "\($0)" }) throws -> FaceNames {
    let suffix = index.map { ".\($0)" } ?? ""
    var result: FaceNames = [], sources: Set<String> = []
    func finishFace() throws {
        guard !result.isEmpty else { return }
        if !sources.isEmpty {
            result[result.count - 1].insert(FaceName(step: step, key: "g" + digest(sources.sorted() + [suffix])))
            sources = []
        }
        // A union with an overlapping copy doubles the names each time. Dropping some could hide a candidate.
        guard result[result.count - 1].count <= 16_384 else {
            throw CADFailure.message("La cara \(result.count) reúne demasiadas caras anteriores.")
        }
    }
    func source(_ row: FXOrigin) throws -> Set<FaceName> {
        let input = row.input == 1 ? base : row.input == 2 ? tool : []
        guard row.source > 0, row.source <= input.count else {
            throw CADFailure.message("El motor indicó un origen inexistente para la cara \(row.face).")
        }
        let names = input[Int(row.source) - 1]
        return row.input == 1 ? names : Set(names.map { FaceName(step: step, key: "t" + digest([$0.text, suffix])) })
    }
    for row in rows {
        if Int(row.face) == result.count + 1 {
            try finishFace()
            result.append([])
        }
        guard row.face > 0, Int(row.face) == result.count else {
            throw CADFailure.message("El motor no indicó el origen de la cara \(result.count + 1).")
        }
        switch Int(row.kind) {
        case FX_KEPT: result[result.count - 1].formUnion(try source(row))
        case FX_GENERATED: sources.insert(digest(try source(row).map(\.text).sorted()))
        case FX_NEW where row.input == 0: result[result.count - 1].insert(FaceName(step: step, key: "n" + role(row.source) + suffix))
        default: throw CADFailure.message("El motor indicó un origen desconocido para la cara \(row.face).")
        }
    }
    try finishFace()
    guard !result.isEmpty else { throw CADFailure.message("El motor no indicó el origen de ninguna cara.") }
    return result
}

/// A body as references see it. Faces and edges are one-based outside and zero-based inside.
struct NamedTopology {
    let names: FaceNames
    private let edges: [FXEdgeTopology]
    private let orientation: String
    private let points: (UInt32) -> SIMD3<Double>?

    /// `orientation` stands for the turns and planes the faces were made with. Twins can swap when those change and nothing else does.
    init(names: FaceNames, edges: some Sequence<FXEdgeTopology>, orientation: String = "",
         points: @escaping (UInt32) -> SIMD3<Double>? = { _ in nil }) throws {
        self.points = points
        self.names = names
        self.orientation = orientation
        self.edges = Array(edges)
        for (i, edge) in self.edges.enumerated() {
            guard [edge.faces.0, edge.faces.1].allSatisfy({ $0 > 0 && $0 <= names.count }) else {
                throw CADFailure.message("La arista \(i + 1) limita con una cara sin origen.")
            }
        }
    }

    func reference(face number: UInt32) throws -> FaceReference {
        guard number > 0, number <= names.count else { throw CADFailure.message("La cara \(number) no existe.") }
        let i = Int(number) - 1
        var result = FaceReference(names: names[i], parts: faces(sharing: names[i]).count, neighbors: neighbors(i))
        if resolve(result) != .found(number) { result.twin = Twin(number: number, body: summary) }
        return result
    }

    func reference(edge number: UInt32) throws -> EdgeReference {
        guard number > 0, number <= edges.count else { throw CADFailure.message("La arista \(number) no existe.") }
        let i = Int(number) - 1, sides = sides(i)
        var result = EdgeReference(sides: sides, parts: edges(between: sides).count, ends: ends(i))
        if resolve(result) != .found(number) { result.twin = Twin(number: number, body: summary) }
        return result
    }

    /// The face of `edge` that the first side of the reference stands for, which says which way the edge goes.
    /// Nil when both faces could be it, or neither.
    func face(of edge: UInt32, as reference: EdgeReference) -> UInt32? {
        guard edge > 0, edge <= edges.count, reference.sides.count == 2 else { return nil }
        let (a, b) = pair(Int(edge) - 1)
        if a == b { return UInt32(a + 1) }
        func fits(_ face: Int, _ side: Int) -> Bool { !names[face].isDisjoint(with: reference.sides[side]) }
        let first = fits(a, 0) && fits(b, 1), second = fits(b, 0) && fits(a, 1)
        return first == second ? nil : UInt32((first ? a : b) + 1)
    }

    func resolve(_ reference: FaceReference) -> Resolution {
        choose(faces(sharing: reference.names), parts: reference.parts, twin: reference.twin, expected: reference.neighbors, around: neighbors)
    }

    func resolve(_ reference: EdgeReference) -> Resolution {
        guard reference.sides.count == 2 else { return .lost }
        return choose(edges(between: reference.sides), parts: reference.parts, twin: reference.twin, expected: reference.ends, around: ends)
    }

    /// The two vertices or faces of `edge`, each with the names that tell it apart.
    private func sidesToAnchor(_ edge: UInt32, _ anchoring: Anchoring) -> [(number: UInt32, names: Set<FaceName>)] {
        guard edge > 0, edge <= edges.count else { return [] }
        let i = Int(edge) - 1, (a, b) = pair(i)
        if anchoring == .faces { return a == b ? [] : [(UInt32(a + 1), names[a]), (UInt32(b + 1), names[b])] }
        let vertices = [edges[i].vertices.0, edges[i].vertices.1]
        guard !vertices.contains(0), vertices[0] != vertices[1] else { return [] }
        return vertices.map { vertex in
            var around: Set<Int> = []
            for j in edges.indices where edges[j].vertices.0 == vertex || edges[j].vertices.1 == vertex {
                let (c, d) = pair(j)
                around.formUnion([c, d])
            }
            return (vertex, joined(around.subtracting([a, b])))
        }
    }

    /// The two vertices or faces of `edge` a detail with two measures can start from.
    func sides(of edge: UInt32, _ anchoring: Anchoring) -> [UInt32] { sidesToAnchor(edge, anchoring).map(\.number) }

    func anchor(edge: UInt32, at number: UInt32, _ anchoring: Anchoring) -> EdgeAnchor? {
        let both = sidesToAnchor(edge, anchoring)
        guard let i = both.firstIndex(where: { $0.number == number }) else { return nil }
        var result = EdgeAnchor(first: both[i].names, second: both[1 - i].names)
        if resolve(result, edge: edge, anchoring) != number { result.twin = Twin(number: number, body: summary) }
        return result
    }

    /// The vertex or face the anchor stands for, only when exactly one of the two ways round fits.
    func resolve(_ anchor: EdgeAnchor, edge: UInt32, _ anchoring: Anchoring) -> UInt32? {
        let both = sidesToAnchor(edge, anchoring)
        guard both.count == 2 else { return nil }
        if let twin = anchor.twin {
            return twin.body == summary && both.contains { $0.number == twin.number } ? twin.number : nil
        }
        func fits(_ found: Set<FaceName>, _ saved: Set<FaceName>) -> Bool { saved.isEmpty ? found.isEmpty : !found.isDisjoint(with: saved) }
        let matches = [0, 1].filter { fits(both[$0].names, anchor.first) && fits(both[1 - $0].names, anchor.second) }
        return matches.count == 1 ? both[matches[0]].number : nil
    }

    /// The end of `edge` that is at `position`.
    func end(of edge: UInt32, at position: [Double]) throws -> UInt32 {
        let found = sidesToAnchor(edge, .ends).map(\.number).filter {
            guard position.count == 3, let point = points($0) else { return false }
            return simd_distance(point, SIMD3(position[0], position[1], position[2])) <= 0.001
        }
        guard found.count == 1 else { throw CADFailure.message("startMm debe coincidir con un extremo de la arista.") }
        return found[0]
    }

    /// The order of the rows and of the ends of each edge counts: turning a cylinder half a turn changes nothing else.
    private var summary: String {
        digest([orientation] + names.map { digest(sorted($0).map(\.text)) } + edges.map { "\($0.faces) \($0.vertices)" })
    }

    /// A lone candidate that was always alone is the one, whatever is around it now.
    ///
    /// Otherwise its surroundings must be exactly the saved ones, and no other candidate may have all of them, not even
    /// among others: what only sets two parts apart by being absent can move from one to the other. The closest match is
    /// never enough, because the parts of a face share most of their surroundings and the right one may be gone.
    private func choose(_ candidates: [Int], parts: Int, twin: Twin?, expected: Set<FaceName>,
                        around: (Int) -> Set<FaceName>) -> Resolution {
        guard let first = candidates.first else { return .lost }
        if let twin {
            guard candidates.contains(Int(twin.number) - 1), twin.body == summary else { return .ambiguous(candidates.count) }
            return .found(twin.number)
        }
        if candidates.count == 1, parts == 1 { return .found(UInt32(first + 1)) }
        let matches = candidates.map { ($0, around($0)) }.filter { expected.isSubset(of: $0.1) }
        guard matches.count == 1, matches[0].1 == expected else { return .ambiguous(candidates.count) }
        return .found(UInt32(matches[0].0 + 1))
    }

    private func faces(sharing wanted: Set<FaceName>) -> [Int] {
        names.indices.filter { !names[$0].isDisjoint(with: wanted) }
    }

    private func edges(between wanted: [Set<FaceName>]) -> [Int] {
        let first = Set(faces(sharing: wanted[0])), second = Set(faces(sharing: wanted[1]))
        return edges.indices.filter {
            let (a, b) = pair($0)
            return first.contains(a) && second.contains(b) || first.contains(b) && second.contains(a)
        }
    }

    private func pair(_ edge: Int) -> (Int, Int) { (Int(edges[edge].faces.0) - 1, Int(edges[edge].faces.1) - 1) }

    private func sides(_ edge: Int) -> [Set<FaceName>] {
        let (a, b) = pair(edge)
        return [names[a], names[b]]
    }

    private func neighbors(_ face: Int) -> Set<FaceName> {
        var around: Set<Int> = []
        for i in edges.indices {
            let (a, b) = pair(i)
            if a == face { around.insert(b) }
            if b == face { around.insert(a) }
        }
        return joined(around.subtracting([face]))
    }

    private func ends(_ edge: Int) -> Set<FaceName> {
        // Zero means no vertex.
        let vertices = Set([edges[edge].vertices.0, edges[edge].vertices.1]).subtracting([0])
        var around: Set<Int> = []
        for i in edges.indices where vertices.contains(edges[i].vertices.0) || vertices.contains(edges[i].vertices.1) {
            let (a, b) = pair(i)
            around.formUnion([a, b])
        }
        let (a, b) = pair(edge)
        return joined(around.subtracting([a, b]))
    }

    private func joined(_ faces: Set<Int>) -> Set<FaceName> { faces.reduce(into: []) { $0.formUnion(names[$1]) } }
}

/// The face or edge an operation works on.
struct Selection: Equatable {
    let body: UUID
    /// One-based, and zero when there is none. They hold for the current revision only, and a reference decides over them.
    var face: UInt32, edge: UInt32
    var faceReference: FaceReference?
    var edgeReference: EdgeReference?
    var anchoring: Anchoring? = nil
    var anchor: EdgeAnchor? = nil
    var anchorNumber: UInt32? = nil
    var startMm: [Double]? = nil
    var walls: [Wall]? = nil
    var isPinned: Bool { faceReference != nil || edgeReference != nil }

    /// Finds what the reference stands for in `shape`, or makes one for the number. If that is not possible the number stays alone.
    /// Throws a `StepStop` when what it stands for is gone or could be several.
    mutating func pin(to shape: () throws -> NamedTopology) throws {
        try pinElement(to: shape)
        for i in (walls ?? []).indices {
            var wall = Selection(body: body, face: walls![i].face, edge: 0, faceReference: walls![i].reference)
            do { try wall.pinElement(to: shape) }
            catch let stop as StepStop {
                throw StepStop(cause: stop.cause, message: "No se puede seguir una de las paredes. Quítalas y elígelas de nuevo.")
            }
            walls![i] = Wall(face: wall.face, reference: wall.faceReference)
        }
        guard let anchoring, edge != 0 else { return }
        let what = anchoring == .ends ? "el extremo inicial" : "la cara A"
        let topology = try shape()
        if let anchor {
            guard let number = topology.resolve(anchor, edge: edge, anchoring) else {
                throw StepStop(cause: .ambiguous, message: "No se puede saber cuál es ahora \(what).")
            }
            anchorNumber = number
        } else {
            if let startMm { anchorNumber = try topology.end(of: edge, at: startMm) }
            guard let number = anchorNumber, let made = topology.anchor(edge: edge, at: number, anchoring) else {
                throw CADFailure.message("Falta \(what) de la arista elegida.")
            }
            (anchor, startMm) = (made, nil)
        }
    }

    private mutating func pinElement(to shape: () throws -> NamedTopology) throws {
        guard isPinned else {
            if edge != 0 { edgeReference = try? shape().reference(edge: edge) }
            else { faceReference = try? shape().reference(face: face) }
            return
        }
        let what = edgeReference == nil ? "cara" : "arista"
        switch try edgeReference.map(shape().resolve) ?? faceReference.map(shape().resolve) ?? .lost {
        case .found(let number): if edgeReference == nil { face = number } else { edge = number }
        case .lost: throw StepStop(cause: .lost, message: "Ya no existe la \(what) elegida.")
        case .ambiguous: throw StepStop(cause: .ambiguous, message: "No se puede saber cuál es ahora la \(what) elegida.")
        }
    }
}

extension Operation {
    var selection: Selection? {
        get {
            switch self {
            case .detail(let body, let detail, _):
                guard detail.face != 0 || detail.edge != 0 else { return nil }
                return Selection(body: body, face: detail.face, edge: detail.edge, faceReference: detail.faceReference, edgeReference: detail.edgeReference,
                                 anchoring: detail.kind.anchoring, anchor: detail.anchor, anchorNumber: detail.anchorNumber, startMm: detail.startMm,
                                 walls: detail.walls)
            case .press(let body, let face, _, let reference): return Selection(body: body, face: face, edge: 0, faceReference: reference)
            case .polygon(let profile): return profile.support.map { Selection(body: $0.body, face: $0.face, edge: 0, faceReference: $0.reference) }
            default: return nil
            }
        }
        set {
            guard let newValue else { return }
            switch self {
            case .detail(let body, var detail, let size):
                (detail.face, detail.edge) = (newValue.face, newValue.edge)
                (detail.faceReference, detail.edgeReference) = (newValue.faceReference, newValue.edgeReference)
                (detail.anchor, detail.anchorNumber, detail.startMm) = (newValue.anchor, newValue.anchorNumber, newValue.startMm)
                detail.walls = newValue.walls
                self = .detail(body, detail, size)
            case .press(let body, _, let distance, _): self = .press(body, newValue.face, distance, newValue.faceReference)
            case .polygon(var profile):
                profile.support?.face = newValue.face
                profile.support?.reference = newValue.faceReference
                self = .polygon(profile)
            default: break
            }
        }
    }
}

extension Project {
    /// A number without a reference only holds while the body it was picked on is made in the same way.
    ///
    /// The edit fails instead of stopping the step: the document could not tell later that the number was already wrong.
    func checkNumbers(since shown: Project) throws {
        let old = Dictionary(shown.features.map { ($0.id, $0.operation) }, uniquingKeysWith: { $1 })
        let now = Dictionary(features.map { ($0.id, $0.operation) }, uniquingKeysWith: { $1 })
        let graph = StepGraph(self), before = StepGraph(shown)
        for feature in features {
            guard let selection = feature.operation.selection, !selection.isPinned, let picked = old[feature.id]?.selection,
                  !picked.isPinned, (picked.face, picked.edge) == (selection.face, selection.edge) else { continue }
            let sources = graph.ancestors(of: feature.id)
            guard sources == before.ancestors(of: feature.id), sources.allSatisfy({ now[$0] == old[$0] }) else {
                throw CADFailure.message("\(feature.title) · No se puede seguir la cara o arista elegida tras este cambio. Elimina el paso y créalo de nuevo.")
            }
        }
    }
}
