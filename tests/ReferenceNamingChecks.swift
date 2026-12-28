import Foundation
import OtriformEngine

private let left: UInt32 = 1, right: UInt32 = 2, front: UInt32 = 3, back: UInt32 = 4, bottom: UInt32 = 5, top: UInt32 = 6

private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

private func new(_ face: UInt32, _ role: UInt32) -> FXOrigin { FXOrigin(face: face, input: 0, source: role, kind: UInt32(FX_NEW)) }
private func kept(_ face: UInt32, _ source: UInt32, tool: Bool = false) -> FXOrigin {
    FXOrigin(face: face, input: tool ? 2 : 1, source: source, kind: UInt32(FX_KEPT))
}
private func generated(_ face: UInt32, _ sources: UInt32...) -> [FXOrigin] {
    sources.map { FXOrigin(face: face, input: 1, source: $0, kind: UInt32(FX_GENERATED)) }
}

private func edge(_ a: UInt32, _ b: UInt32, _ v: UInt32 = 0, _ w: UInt32 = 0) -> FXEdgeTopology {
    FXEdgeTopology(faces: (a, b), vertices: (v, w))
}

/// Edges of a solid with flat faces, from the three faces that meet in each vertex. Two faces that share several edges list the vertices of each one together.
private func edges(_ corners: [[UInt32]]) -> [FXEdgeTopology] {
    var ends: [[UInt32]: [UInt32]] = [:]
    for (i, corner) in corners.enumerated() {
        let c = corner.sorted()
        for pair in [[c[0], c[1]], [c[0], c[2]], [c[1], c[2]]] { ends[pair, default: []].append(UInt32(i + 1)) }
    }
    return ends.keys.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { pair in
        let v = ends[pair]!
        return stride(from: 0, to: v.count, by: 2).map { edge(pair[0], pair[1], v[$0], v[$0 + 1]) }
    }
}

private let boxCorners = [bottom, top].flatMap { z in [left, right].flatMap { x in [front, back].map { [x, $0, z] } } }
private let boxRows = (1...6).map { new($0, $0) }
private func box(_ step: Int) throws -> FaceNames { try faceNames(boxRows, step: id(step)) }

private func number(_ body: [FXEdgeTopology], _ a: UInt32, _ b: UInt32, _ occurrence: Int = 0) -> UInt32 {
    UInt32(body.indices.filter { Set([body[$0].faces.0, body[$0].faces.1]) == Set([a, b]) }[occurrence] + 1)
}

/// The same body with its faces and edges numbered backwards.
private func renumbered(_ names: FaceNames, _ edges: [FXEdgeTopology]) throws -> NamedTopology {
    let n = UInt32(names.count + 1)
    return try NamedTopology(names: names.reversed(), edges: edges.reversed().map {
        edge(n - $0.faces.1, n - $0.faces.0, $0.vertices.1, $0.vertices.0)
    })
}

private func rejects(_ what: String, line: UInt = #line, _ action: () throws -> Any) {
    do { _ = try action() } catch {
        precondition(error is CADFailure && !error.localizedDescription.isEmpty, what, line: line)
        return
    }
    preconditionFailure("\(what) accepted", line: line)
}

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: String = "", line: UInt = #line) throws {
    let passed = try condition()
    precondition(passed, what, line: line)
}

func checkReferenceNaming() throws {
    try checkNames()
    try checkUniqueReferences()
    try checkSplitReferences()
    try checkMergedReferences()
    try checkRoundReferences()
    try checkRepeatedReferences()
    try checkPocketCase()
    try checkNamingSpeed()
}

private func checkNames() throws {
    let base = try box(1)
    try expect(base[5] == [FaceName(step: id(1), key: "n6")])
    // Literal keys: a change here breaks the references of saved documents.
    let joined = try faceNames([kept(1, 1), kept(2, 6, tool: true)] + generated(3, 1, 6), base: base, tool: base, step: id(2), index: 3)
    try expect(joined == [base[0], [FaceName(step: id(2), key: "tOuvv+wzkawaKoOr6")], [FaceName(step: id(2), key: "gOqdogIh4EfK4inHS")]], "\(joined)")
    try expect(faceNames(generated(1, 1, 2, 3, 4, 5, 6), base: base, step: id(2)) == [[FaceName(step: id(2), key: "gAq0f+8G4eQRlEdjv")]])
    // The order of the sources and repeated rows do not matter, the repetition does.
    try expect(faceNames(generated(1, 6, 1, 6), base: base, step: id(2), index: 3)[0] == joined[2])
    try expect(faceNames(generated(1, 6, 1), base: base, step: id(2), index: 4)[0] != joined[2])
    try expect(faceNames(generated(1, 6, 1), base: base, step: id(2))[0] != joined[2])
    try expect(faceNames([new(1, 2)], step: id(2), index: 3) == [[FaceName(step: id(2), key: "n2.3")]])

    // Each step generates a face out of the previous one and brings it as a tool.
    var chain = [base[0]]
    for i in 0..<300 {
        chain = try faceNames(generated(1, 1), base: chain, step: id(i + 10))
        chain = try faceNames([kept(1, 1, tool: true)], tool: chain, step: id(i + 10), index: 127)
        try expect(chain[0].count == 1 && chain[0].first!.key.count == 17)
    }
    // Overlapping copies double the names, so that is stopped instead of using up the memory.
    var doubled = [base[0]]
    rejects("Endless names") {
        for i in 0..<20 { doubled = try faceNames([kept(1, 1), kept(1, 1, tool: true)], base: doubled, tool: doubled, step: id(i + 10)) }
        return doubled
    }
    try expect(doubled[0].count == 16_384)

    rejects("No rows") { try faceNames([], base: base, step: id(2)) }
    rejects("Face without rows") { try faceNames([kept(1, 1), kept(3, 2)], base: base, step: id(2)) }
    rejects("First face without rows") { try faceNames([kept(2, 1)], base: base, step: id(2)) }
    rejects("Unsorted rows") { try faceNames([kept(1, 1), kept(2, 2), kept(1, 3)], base: base, step: id(2)) }
    rejects("Face zero") { try faceNames([kept(0, 1)], base: base, step: id(2)) }
    rejects("Huge face") { try faceNames([kept(.max, 1)], base: base, step: id(2)) }
    rejects("Source out of range") { try faceNames([kept(1, 7)], base: base, step: id(2)) }
    rejects("Source zero") { try faceNames([kept(1, 0)], base: base, step: id(2)) }
    rejects("Missing tool") { try faceNames([kept(1, 1, tool: true)], base: base, step: id(2)) }
    rejects("Unknown input") { try faceNames([FXOrigin(face: 1, input: 3, source: 1, kind: UInt32(FX_KEPT))], base: base, tool: base, step: id(2)) }
    rejects("New face with input") { try faceNames([FXOrigin(face: 1, input: 1, source: 1, kind: UInt32(FX_NEW))], base: base, step: id(2)) }
    rejects("Unknown kind") { try faceNames([FXOrigin(face: 1, input: 1, source: 1, kind: 9)], base: base, step: id(2)) }
    rejects("Edge on a face without rows") { try NamedTopology(names: base, edges: [edge(6, 7)]) }
    rejects("Edge on face zero") { try NamedTopology(names: base, edges: [edge(0, 1)]) }
}

private func checkUniqueReferences() throws {
    let names = try box(1), lines = edges(boxCorners), body = try NamedTopology(names: names, edges: lines)
    try expect(lines.count == 12)
    let turned = try renumbered(names, lines)
    for n in UInt32(1)...6 {
        let reference = try body.reference(face: n)
        try expect(reference.parts == 1 && reference.neighbors.count == 4)
        try expect(body.resolve(reference) == .found(n) && turned.resolve(reference) == .found(7 - n))
        let saved = try JSONEncoder().encode(reference), opened = try JSONDecoder().decode(FaceReference.self, from: saved)
        try expect(opened == reference)
        // The same set filled in another order has to give the same file.
        let shuffled = FaceReference(names: reference.names, parts: 1, neighbors: Set(reference.neighbors.sorted { $0.key > $1.key }))
        try expect(JSONEncoder.sorted.encode(shuffled) == JSONEncoder.sorted.encode(opened))
    }
    for n in UInt32(1)...12 {
        let reference = try body.reference(edge: n)
        try expect(reference.parts == 1 && reference.sides.count == 2 && reference.ends.count == 2)
        try expect(body.resolve(reference) == .found(n) && turned.resolve(reference) == .found(13 - n))
        try expect(JSONDecoder().decode(EdgeReference.self, from: JSONEncoder().encode(reference)) == reference)
    }
    let layout = String(decoding: try JSONEncoder.sorted.encode(body.reference(face: top)), as: UTF8.self)
    let around = (1...4).map { "{\"key\":\"n\($0)\",\"step\":\"\(id(1))\"}" }.joined(separator: ",")
    try expect(layout == "{\"names\":[{\"key\":\"n6\",\"step\":\"\(id(1))\"}],\"neighbors\":[\(around)],\"parts\":1}", layout)

    let other = try NamedTopology(names: box(2), edges: lines)
    try expect(other.resolve(try body.reference(face: top)) == .lost)
    try expect(other.resolve(try body.reference(edge: 1)) == .lost)
    try expect(body.resolve(EdgeReference(sides: [names[0]], parts: 1, ends: [])) == .lost)
    try expect(body.resolve(EdgeReference(sides: [], parts: 1, ends: [])) == .lost)
    for n in [0, 13, UInt32.max] {
        rejects("Face \(n)") { try body.reference(face: n) }
        rejects("Edge \(n)") { try body.reference(edge: n) }
    }

    // A fillet between top and right, inserted before: the top keeps its place although what is around it changes.
    let corners: [[UInt32]] = [[left, front, bottom], [left, back, bottom], [right, front, bottom], [right, back, bottom],
                               [left, front, top], [left, back, top], [7, front, top], [7, back, top], [7, front, right], [7, back, right]]
    let rounded = edges(corners), after = try NamedTopology(names: faceNames((1...6).map { kept($0, $0) } + generated(7, right, top), base: names, step: id(3)), edges: rounded)
    try expect(after.resolve(try body.reference(face: top)) == .found(top))
    try expect(after.resolve(try body.reference(edge: number(lines, front, top))) == .found(number(rounded, front, top)))
    // The edge it took away is lost, not one of the two new ones.
    try expect(after.resolve(try body.reference(edge: number(lines, right, top))) == .lost)
}

/// A box with a groove from front to back. Tops are 6 and 7, walls 8 and 9, floor 10.
private let grooveCorners: [[UInt32]] = [
    [left, front, bottom], [left, back, bottom], [right, front, bottom], [right, back, bottom],
    [left, front, 6], [left, back, 6], [8, front, 6], [8, back, 6], [right, front, 7], [right, back, 7], [9, front, 7], [9, back, 7],
    [8, front, 10], [8, back, 10], [9, front, 10], [9, back, 10]
]
private let grooveRows = (1...6).map { kept($0, $0) }
    + [kept(7, top), kept(8, left, tool: true), kept(9, right, tool: true), kept(10, bottom, tool: true)]

private func checkSplitReferences() throws {
    let base = try box(1), whole = try NamedTopology(names: base, edges: edges(boxCorners))
    let names = try faceNames(grooveRows, base: base, tool: box(2), step: id(3)), lines = edges(grooveCorners)
    let split = try NamedTopology(names: names, edges: lines), turned = try renumbered(names, lines)
    try expect(names[5] == names[6] && lines.count == 24)
    for n in [6, 7] as [UInt32] {
        let reference = try split.reference(face: n), rim = number(lines, front, n), line = try split.reference(edge: rim)
        try expect(reference.parts == 2 && split.resolve(reference) == .found(n) && turned.resolve(reference) == .found(11 - n))
        try expect(line.parts == 2 && split.resolve(line) == .found(rim) && turned.resolve(line) == .found(25 - rim))
        // Before the split there is a single face, which is not the part that was picked.
        try expect(whole.resolve(reference) == .ambiguous(1) && whole.resolve(line) == .ambiguous(1))
    }
    // Picked whole and split later, either part could be meant.
    try expect(split.resolve(try whole.reference(face: top)) == .ambiguous(2))
    try expect(split.resolve(try whole.reference(edge: number(edges(boxCorners), front, top))) == .ambiguous(2))

    // The groove moves to the left end and only the right part remains: 6 top, 7 wall, 8 floor.
    let step: [[UInt32]] = [[left, front, bottom], [left, back, bottom], [right, front, bottom], [right, back, bottom], [left, front, 8], [left, back, 8],
                            [7, front, 8], [7, back, 8], [7, front, top], [7, back, top], [right, front, top], [right, back, top]]
    let one = try NamedTopology(names: faceNames((1...6).map { kept($0, $0) } + [kept(7, right, tool: true), kept(8, bottom, tool: true)],
                                                 base: base, tool: box(2), step: id(3)), edges: edges(step))
    let ridge = number(edges(step), front, top)
    try expect(one.resolve(try split.reference(face: 6)) == .ambiguous(1) && one.resolve(try split.reference(face: 7)) == .found(top))
    try expect(one.resolve(try split.reference(edge: number(lines, front, 6))) == .ambiguous(1))
    try expect(one.resolve(try split.reference(edge: number(lines, front, 7))) == .found(ridge))

    // A hole in one part changes what is around it. It is the closest one, but that is not enough.
    let drilled = try NamedTopology(names: faceNames((1...10).map { kept($0, $0) } + [new(11, 1)], base: names, step: id(4)),
                                    edges: lines + [edge(6, 11, 90, 90), edge(bottom, 11, 91, 91), edge(11, 11, 90, 91)])
    try expect(drilled.resolve(try split.reference(face: 6)) == .ambiguous(2) && drilled.resolve(try split.reference(face: 7)) == .found(7))
    // A part that differs only in what it lacks cannot be told apart once that moves to the other one.
    let alike = [names[5], names[5], names[0], names[1]], notch = [edge(1, 3), edge(2, 3), edge(2, 4)]
    let absent = try NamedTopology(names: alike, edges: notch).reference(face: 1)
    try expect(absent.twin?.number == 1 && NamedTopology(names: alike, edges: notch).resolve(absent) == .found(1))
    try expect(NamedTopology(names: alike, edges: [edge(2, 3), edge(1, 3), edge(1, 4)]).resolve(absent) == .ambiguous(2))
    let saved = try NamedTopology(names: alike, edges: notch).reference(face: 2)
    try expect(NamedTopology(names: alike, edges: [edge(2, 3), edge(1, 3), edge(1, 4)]).resolve(saved) == .found(1))
    // Two parts with the same surroundings, also when only one remains.
    try expect(NamedTopology(names: alike, edges: [edge(1, 3), edge(2, 3)]).resolve(FaceReference(names: names[5], parts: 2, neighbors: names[0])) == .ambiguous(2))
}

private func checkMergedReferences() throws {
    // Two boxes side by side: with the same height the union has one top, and otherwise two.
    let a = try box(1), b = try box(2), lines = edges(boxCorners)
    let level = (1...6).flatMap { n in n == left ? [kept(n, n)] : n == right ? [kept(n, n, tool: true)] : [kept(n, n), kept(n, n, tool: true)] }
    let merged = try NamedTopology(names: faceNames(level, base: a, tool: b, step: id(3)), edges: lines)
    try expect(merged.names[5].count == 2)
    let face = try merged.reference(face: top), line = try merged.reference(edge: number(lines, front, top))
    try expect(face.parts == 1 && line.parts == 1)
    // 6 low top, 7 high top, 8 the wall between them.
    let corners: [[UInt32]] = [[left, front, bottom], [left, back, bottom], [right, front, bottom], [right, back, bottom], [left, front, 6], [left, back, 6],
                               [8, front, 6], [8, back, 6], [8, front, 7], [8, back, 7], [right, front, 7], [right, back, 7]]
    let uneven = level.dropLast() + [kept(7, top, tool: true), kept(8, left, tool: true)]
    let apart = try NamedTopology(names: faceNames(uneven, base: a, tool: b, step: id(3)), edges: edges(corners))
    try expect(apart.resolve(face) == .ambiguous(2) && apart.resolve(line) == .ambiguous(2))
    try expect(merged.resolve(face) == .found(top) && merged.resolve(line) == .found(number(lines, front, top)))
    // Picked before the merge, the merged face contains it.
    try expect(merged.resolve(try apart.reference(face: 6)) == .found(top) && merged.resolve(try apart.reference(face: 7)) == .found(top))
}

private func checkRoundReferences() throws {
    // Side, bottom and top. Whole circles have one vertex, where the seam ends.
    let names = try faceNames((1...3).map { new($0, $0) }, step: id(1)), lines = [edge(1, 2, 1, 1), edge(1, 1, 1, 2), edge(1, 3, 2, 2)]
    let cylinder = try NamedTopology(names: names, edges: lines), seam = try cylinder.reference(edge: 2), circle = try cylinder.reference(edge: 1)
    try expect(seam.sides[0] == seam.sides[1] && seam.ends == names[1].union(names[2]) && circle.ends.isEmpty)
    try expect(cylinder.reference(face: 1).neighbors == names[1].union(names[2]))
    let turned = try renumbered(names, lines)
    for n in UInt32(1)...3 { try expect(turned.resolve(try cylinder.reference(edge: n)) == .found(4 - n)) }
    // Without vertices.
    let loops = try NamedTopology(names: names, edges: [edge(1, 2), edge(1, 3)])
    try expect(loops.resolve(circle) == .found(1) && loops.resolve(seam) == .lost)
    try expect(loops.reference(edge: 1).ends.isEmpty)

    // A flat along the cylinder shares two edges with it, with the same faces at both ends.
    let flatEdges = [edge(1, 4, 1, 2), edge(1, 4, 3, 4), edge(1, 2, 1, 3), edge(4, 2, 1, 3), edge(1, 3, 2, 4), edge(4, 3, 2, 4)]
    let flat = try NamedTopology(names: names + [[FaceName(step: id(2), key: "n1")]], edges: flatEdges)
    for n in [1, 2] as [UInt32] {
        let twin = try flat.reference(edge: n), saved = try JSONDecoder().decode(EdgeReference.self, from: JSONEncoder().encode(twin))
        try expect(twin.twin?.number == n && saved == twin && flat.resolve(saved) == .found(n))
        // Any change in the body, even just in the order of its edges or of their ends, makes it doubtful.
        try expect(renumbered(flat.names, flatEdges).resolve(twin) == .ambiguous(2))
        let turned = flatEdges.map { edge($0.faces.0, $0.faces.1, $0.vertices.1, $0.vertices.0) }
        try expect(NamedTopology(names: flat.names, edges: turned).resolve(twin) == .ambiguous(2))
        try expect(cylinder.resolve(twin) == .lost)
        var forged = twin
        forged.twin = Twin(number: 6, body: twin.twin!.body)
        try expect(flat.resolve(forged) == .ambiguous(2))
    }
    for n in UInt32(3)...6 { try expect(flat.resolve(try flat.reference(edge: n)) == .found(n)) }
    for n in UInt32(1)...4 { try expect(flat.resolve(try flat.reference(face: n)) == .found(n)) }
    try expect(flat.resolve(EdgeReference(sides: [flat.names[0], flat.names[3]], parts: 1, ends: [])) == .ambiguous(2))
}

private func checkRepeatedReferences() throws {
    let base = try box(1), lines = edges(boxCorners)
    // Joined to its own moved copy without touching it: twelve faces, all different.
    let copy = try faceNames((1...6).map { kept($0, $0) }, base: base, step: id(2))
    try expect(copy == base)
    let far = lines.map { edge($0.faces.0 + 6, $0.faces.1 + 6, $0.vertices.0 + 8, $0.vertices.1 + 8) }
    let rows = (1...6).map { kept($0, $0) } + (1...6).map { kept($0 + 6, $0, tool: true) }
    let both = try NamedTopology(names: faceNames(rows, base: base, tool: copy, step: id(3)), edges: lines + far)
    try expect(Set(both.names).count == 12)
    for n in UInt32(1)...12 { try expect(both.resolve(try both.reference(face: n)) == .found(n)) }
    for n in UInt32(1)...24 { try expect(both.resolve(try both.reference(edge: n)) == .found(n)) }
    try expect(both.resolve(try NamedTopology(names: base, edges: lines).reference(face: top)) == .found(top))

    // A pattern puts its repetitions one by one on the result, and so do several holes.
    func pattern(_ count: Int) throws -> FaceNames {
        try (0..<count).reduce(base) { names, i in
            let n = UInt32(names.count)
            return try faceNames((1...n).map { kept($0, $0) } + (1...6).map { kept(n + $0, $0, tool: true) }, base: names, tool: copy, step: id(4), index: i)
        }
    }
    func holes(_ count: Int) throws -> FaceNames {
        try (0..<count).reduce(base) { names, i in
            let n = UInt32(names.count)
            return try faceNames((1...n).map { kept($0, $0) } + [new(n + 1, 1)], base: names, step: id(5), index: i)
        }
    }
    let four = try pattern(4), bores = try holes(4)
    try expect(Set(four).count == 30 && Set(bores).count == 10)
    let third = try NamedTopology(names: four, edges: []).reference(face: 6 + 2 * 6 + top)
    let hole = try NamedTopology(names: bores, edges: []).reference(face: 9)
    // One more, and everything numbered backwards.
    try expect(NamedTopology(names: pattern(5).reversed(), edges: []).resolve(third) == .found(37 - 24))
    try expect(NamedTopology(names: holes(5).reversed(), edges: []).resolve(hole) == .found(12 - 9))
    try expect(NamedTopology(names: holes(2), edges: []).resolve(hole) == .lost)
}

/// The case of section 4 of README-INTEGRACION.md, with its numbers: moving the pocket turns edge 15 into edge 18.
private func checkPocketCase() throws {
    func ordered(_ lines: [FXEdgeTopology], _ places: [(UInt32, UInt32, Int)]) -> [FXEdgeTopology] {
        let chosen = places.map { Int(number(lines, $0.0, $0.1)) - 1 }
        var result = lines.indices.filter { !chosen.contains($0) }.map { lines[$0] }
        for (i, place) in zip(chosen, places) { result.insert(lines[i], at: place.2 - 1) }
        return result
    }
    let base = try box(1), tool = try faceNames((1...6).map { kept($0, $0) }, base: box(2), step: id(3))
    // Walls 7 left, 8 right, 9 back, floor 10, and 11 front only while the pocket is closed.
    let walls = [kept(7, left, tool: true), kept(8, right, tool: true), kept(9, back, tool: true), kept(10, bottom, tool: true)]
    let closed = boxCorners + [[7, 9, top], [7, 9, 10], [8, 9, top], [8, 9, 10], [7, 11, top], [7, 11, 10], [8, 11, top], [8, 11, 10]]
    let open = boxCorners.filter { !($0.contains(front) && $0.contains(top)) } + [
        [left, front, top], [7, front, top], [8, front, top], [right, front, top], [7, front, 10], [8, front, 10],
        [7, 9, top], [7, 9, 10], [8, 9, top], [8, 9, 10]
    ]
    let before = try NamedTopology(names: faceNames((1...6).map { kept($0, $0) } + walls + [kept(11, front, tool: true)], base: base, tool: tool, step: id(4)),
                                   edges: ordered(edges(closed), [(right, back, 15)]))
    let moved = ordered(edges(open), [(9, top, 15), (right, back, 18)])
    let after = try NamedTopology(names: faceNames((1...6).map { kept($0, $0) } + walls, base: base, tool: tool, step: id(4)), edges: moved)
    try expect(number(moved, 9, top) == 15 && moved.count == 24)
    try expect(after.resolve(try before.reference(edge: 15)) == .found(18))
    try expect(after.resolve(try before.reference(face: 11)) == .lost)
}

private func checkNamingSpeed() throws {
    // A prism of 498 sides. Each step renames one side as if it came from a tool, and picks and resolves a face and an edge.
    let sides = UInt32(498), count = sides + 2
    let lines = (1...sides).flatMap { i in
        let next = i % sides + 1
        return [edge(i, sides + 1, i, next), edge(i, count, sides + i, sides + next), edge(i, next, next, sides + next)]
    }
    var names = try faceNames((1...count).map { new($0, $0) }, step: id(1))
    let clock = ContinuousClock()
    var naming = Duration.zero, resolving = Duration.zero
    for step in 0..<500 {
        let changed = UInt32(step) % sides + 1
        naming += try clock.measure {
            names = try faceNames((1...count).map { kept($0, $0, tool: $0 == changed) }, base: names, tool: names, step: id(step + 2))
        }
        resolving += try clock.measure {
            let body = try NamedTopology(names: names, edges: lines)
            try expect(body.resolve(try body.reference(face: changed)) == .found(changed))
            try expect(body.resolve(try body.reference(edge: changed)) == .found(changed))
        }
    }
    try expect(naming + resolving < .seconds(30))
    print("References: 500 faces and 500 steps, names \(naming.formatted(.units(allowed: [.milliseconds]))), picks and resolutions \(resolving.formatted(.units(allowed: [.milliseconds]))).")
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }
}
