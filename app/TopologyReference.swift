import Foundation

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
