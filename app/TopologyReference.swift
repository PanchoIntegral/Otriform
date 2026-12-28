import CryptoKit
import Foundation
import OtriformEngine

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
}

/// An edge, as the faces that meet in it.
struct EdgeReference: Codable, Hashable {
    /// One entry for each side. Both are equal in the seam of a cylinder.
    var sides: [Set<FaceName>]
    var parts: Int
    /// Names of the other faces that touch its ends.
    var ends: Set<FaceName>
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
    }
}

extension EdgeReference {
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(sides.map(sorted), forKey: .sides)
        try values.encode(parts, forKey: .parts)
        try values.encode(sorted(ends), forKey: .ends)
    }
}

private func sorted(_ names: Set<FaceName>) -> [FaceName] {
    names.map { ($0.text, $0) }.sorted { $0.0 < $1.0 }.map(\.1)
}

private extension FaceName {
    var text: String { "\(step.uuidString)/\(key)" }
}

/// Always 16 characters, and the same in every run, unlike `Hasher`.
private func digest(_ parts: [String]) -> String {
    Data(SHA256.hash(data: Data(parts.joined(separator: "|").utf8)).prefix(12)).base64EncodedString()
}

/// The names of each face of a body. Face n is at n - 1.
typealias FaceNames = [Set<FaceName>]

/// Names the faces that one engine call returned. `rows` come from `fx_origins` and `index` tells apart the calls a step repeats.
///
/// What the tool brings is renamed, so a body joined to its own copy does not repeat names.
func faceNames(_ rows: some Sequence<FXOrigin>, base: FaceNames = [], tool: FaceNames = [],
               step: UUID, index: Int? = nil) throws -> FaceNames {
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
        case FX_NEW where row.input == 0: result[result.count - 1].insert(FaceName(step: step, key: "n\(row.source)" + suffix))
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

    init(names: FaceNames, edges: some Sequence<FXEdgeTopology>) throws {
        self.names = names
        self.edges = Array(edges)
        for (i, edge) in self.edges.enumerated() {
            guard [edge.faces.0, edge.faces.1].allSatisfy({ $0 > 0 && $0 <= names.count }) else {
                throw CADFailure.message("La arista \(i + 1) limita con una cara sin origen.")
            }
        }
    }

    /// Fails when names cannot tell this face from another one, since the reference would already be ambiguous.
    func reference(face number: UInt32) throws -> FaceReference {
        guard number > 0, number <= names.count else { throw CADFailure.message("La cara \(number) no existe.") }
        let i = Int(number) - 1
        let result = FaceReference(names: names[i], parts: faces(sharing: names[i]).count, neighbors: neighbors(i))
        guard resolve(result) == .found(number) else {
            throw CADFailure.message("La cara \(number) no se distingue de otra igual.")
        }
        return result
    }

    func reference(edge number: UInt32) throws -> EdgeReference {
        guard number > 0, number <= edges.count else { throw CADFailure.message("La arista \(number) no existe.") }
        let i = Int(number) - 1, sides = sides(i)
        let result = EdgeReference(sides: sides, parts: edges(between: sides).count, ends: ends(i))
        guard resolve(result) == .found(number) else {
            throw CADFailure.message("La arista \(number) no se distingue de otra igual.")
        }
        return result
    }

    func resolve(_ reference: FaceReference) -> Resolution {
        choose(faces(sharing: reference.names), parts: reference.parts, expected: reference.neighbors, around: neighbors)
    }

    func resolve(_ reference: EdgeReference) -> Resolution {
        guard reference.sides.count == 2 else { return .lost }
        return choose(edges(between: reference.sides), parts: reference.parts, expected: reference.ends, around: ends)
    }

    /// A lone candidate that was always alone is the one, whatever is around it now.
    ///
    /// Otherwise its surroundings must be exactly the saved ones, and no other candidate may have all of them, not even
    /// among others: what only sets two parts apart by being absent can move from one to the other. The closest match is
    /// never enough, because the parts of a face share most of their surroundings and the right one may be gone.
    private func choose(_ candidates: [Int], parts: Int, expected: Set<FaceName>, around: (Int) -> Set<FaceName>) -> Resolution {
        guard let first = candidates.first else { return .lost }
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
