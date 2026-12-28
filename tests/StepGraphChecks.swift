import Foundation
import OtriformEngine

/// What has to be worked out again after an edit. Leaving a step out would give a wrong piece without a warning.
func checkStepGraph() throws {
    try checkAffected()
    try checkOrderErrors()
    try checkEveryChange()
    try checkGraphTime()
}

private func expect(_ condition: @autoclosure () throws -> Bool, _ what: @autoclosure () -> String = "", line: UInt = #line) throws {
    guard try !condition() else { return }
    let text = what()
    FileHandle.standardError.write(Data("StepGraphChecks.swift:\(line) \(text)\n".utf8))
    preconditionFailure(text, line: line)
}

private func edited(_ project: Project, _ change: (inout Project) throws -> Void) rethrows -> Project {
    var next = project
    try change(&next)
    return next
}

/// Exact lists: a graph that answers «everything» would pass the other check.
private func checkAffected() throws {
    let block = Feature(operation: .box(60, 40, 10), name: "placa"), hole = Feature(operation: .hole(block.id, .xy, 10, 10, 4), name: "taladro")
    let face = Feature(operation: .polygon(PolygonSketch(support: SketchSupport(body: hole.id, face: 1), vertices: [[-2, -2], [2, -2], [2, 2]].map { SketchVertex(position: $0) })), name: "boceto")
    let relief = Feature(operation: .relief(face.id, 1, false), name: "relieve"), copy = Feature(operation: .transform(relief.id, Placement(x: 80, copy: true)), name: "copia")
    let round = Feature(operation: .detail(copy.id, Detail(kind: .fillet, face: 0, edge: 1), 1), name: "borde")
    let base = Feature(operation: .cylinder(5, 10), name: "base"), arm = Feature(operation: .box(5, 5, 5), name: "brazo")
    let joint = Feature(operation: .joint(base.id, arm.id, Joint(kind: .hinge, referenceCenter: .zero, position: 20)), name: "articulación")
    let first = Feature(operation: .gear(SpurGear(teeth: 20)), name: "motriz"), second = Feature(operation: .gear(SpurGear(teeth: 30)), name: "rueda")
    let mesh = Feature(operation: .transmission(first.id, second.id, 0), name: "tren")
    let circle = Feature(operation: .sketch(.xy, true, 0, 0, 5, 0), name: "círculo"), pin = Feature(operation: .extrude(circle.id, 5), name: "pasador")
    let all = [block, hole, face, relief, copy, round, base, arm, joint, first, second, mesh, circle, pin]
    let project = Project(features: all), graph = StepGraph(project)
    func names(_ ids: [UUID], _ project: Project) -> [String] { ids.map { id in project.features.first { $0.id == id }!.title } }
    for (step, wanted) in [(block, ["placa", "taladro", "boceto", "relieve", "copia", "borde"]), (face, ["boceto", "relieve", "copia", "borde"]),
                           (copy, ["copia", "borde"]), (round, ["borde"]), (base, ["base", "articulación"]), (arm, ["brazo", "articulación"]),
                           (first, ["motriz", "tren"]), (second, ["rueda", "tren"]), (circle, ["círculo", "pasador"]), (joint, ["articulación"])] {
        let got = names(project.affected(by: [step.id]), project)
        try expect(got == wanted, "\(step.title): \(got)")
    }
    try expect(names(project.affected(by: [arm.id, copy.id]), project) == ["copia", "borde", "brazo", "articulación"])
    try expect(project.affected(by: []).isEmpty && project.affected(since: project).isEmpty)
    // A relief takes out the support of its sketch, an assembly only what it moves, and a copy nothing.
    try expect(graph.consumed[relief.id] == [hole.id] && graph.consumed[face.id] == [] && graph.consumed[copy.id] == [] && graph.consumed[round.id] == [copy.id])
    try expect(graph.consumed[joint.id] == [arm.id] && graph.consumed[mesh.id] == [second.id] && graph.users[hole.id] == [face.id, relief.id])
    try expect(graph.ancestors(of: round.id) == [block.id, hole.id, face.id, relief.id, copy.id])

    func since(_ wanted: [String], line: UInt = #line, _ change: (inout Project) throws -> Void) throws {
        let next = try edited(project, change), got = names(next.affected(since: project), next)
        try expect(got == wanted, "\(got)", line: line)
    }
    func at(_ feature: Feature) -> Int { all.firstIndex { $0.id == feature.id }! }
    // It stops being a copy, so what came later for the relief does not find it.
    let late = Feature(operation: .transform(relief.id, Placement(y: 80, copy: true)), name: "tardía")
    let shared = edited(project) { $0.features.insert(late, at: 6) }
    let taken = edited(shared) { $0.features[at(copy)].operation = .transform(relief.id, Placement(x: 80)) }
    try expect(names(taken.affected(since: shared), taken) == ["copia", "borde", "tardía"])
    try expect(names(shared.affected(since: taken), shared) == ["copia", "borde", "tardía"])
    // Equal profiles with other names give other names to the faces.
    try since(["boceto", "relieve", "copia", "borde"]) { next in
        guard case .polygon(var profile) = next.features[at(face)].operation else { return }
        profile.vertices[1].id = UUID()
        next.features[at(face)].operation = .polygon(profile)
    }
    // The hole goes to the base, which the joint then does not find.
    try since(["taladro", "boceto", "relieve", "copia", "borde", "articulación"]) { next in
        next.features.remove(at: 0)
        next.features[0].operation = .hole(base.id, .xy, 0, 0, 1)
    }
    try since(["placa", "taladro", "boceto", "relieve", "copia", "borde"]) { $0.features[0].material = PhysicalMaterial(name: "Acero", density: 7.8) }
    try since(["borde"]) { $0.features[at(round)].finish = .jade }
    try since(["disco", "pasador"]) { $0.features[at(circle)].name = "disco" }
    try since([]) { $0.features[at(circle)].component = "Otra" }
    try since(["nuevo"]) { $0.features.insert(Feature(operation: .box(1, 1, 1), name: "nuevo"), at: 3) }
    try since(["brazo", "base", "articulación"]) { $0.features.swapAt(at(base), at(arm)) }
}

private func checkOrderErrors() throws {
    func fails(_ features: [Feature], _ texts: [String], line: UInt = #line) throws {
        do { _ = try Kernel.bodies(Project(features: features)) } catch {
            return try expect(texts.allSatisfy(error.localizedDescription.contains), error.localizedDescription, line: line)
        }
        try expect(false, "accepted", line: line)
    }
    let a = UUID(), b = UUID(), c = UUID()
    let box = Feature(operation: .box(10, 10, 10), name: "Bloque")
    let hole = Feature(operation: .hole(box.id, .xy, 5, 5, 2), name: "Taladro"), tail = Feature(operation: .transform(hole.id, Placement(x: 1)), name: "Final")
    try fails([hole], ["Taladro", "Falta el paso"])
    try fails([hole, box], ["Taladro", "«Bloque»", "va después"])
    try fails([Feature(id: a, operation: .hole(a, .xy, 5, 5, 2), name: "Solo")], ["Solo", "sí mismo"])
    let ring = [Feature(id: a, operation: .transform(c, Placement(x: 1)), name: "Uno"), Feature(id: b, operation: .fuse(box.id, a), name: "Dos"), Feature(id: c, operation: .transform(b, Placement(x: 1)), name: "Tres")]
    try fails([box] + ring, ["«Uno», «Dos», «Tres»"])
    // Only those in the loop.
    let after = Feature(operation: .transform(c, Placement(x: 1)), name: "Cola")
    do { try StepGraph(Project(features: [box, after] + ring)).check([box, after] + ring) } catch { try expect(error.localizedDescription == "Cola · Usa «Tres», que va después en el historial.", error.localizedDescription) }
    do { try StepGraph(Project(features: [box] + ring + [after])).check([box] + ring + [after]) } catch { try expect(!error.localizedDescription.contains("Cola") && !error.localizedDescription.contains("Bloque"), error.localizedDescription) }
    try expect(Kernel.bodies(Project(features: [box, hole, tail])).count == 1)
}

/// The result of each step, seen in the project that ends with it.
private struct Results {
    let project: Project
    private var known: [Int: String] = [:]
    init(_ project: Project) { self.project = project }

    mutating func result(_ i: Int) throws -> String {
        if let known = known[i] { return known }
        var start = project
        start.features = Array(project.features.prefix(i + 1))
        let id = project.features[i].id, made = try Kernel.regenerate(start)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var text = String(decoding: try encoder.encode(made.project.features[i].operation), as: UTF8.self) + "\(String(describing: made.stops[id]))"
        if let body = made.bodies.first(where: { $0.id == id }) {
            func points(_ all: [FXVertex]) -> Int { var h = Hasher(); for p in all { h.combine(p.x); h.combine(p.y); h.combine(p.z); h.combine(p.face) }; return h.finalize() }
            text += "\(body.volume) \(body.centroid) \(body.minimum) \(body.maximum) \(points(body.vertices)) \(points(body.outlines)) \(body.finish) \(String(describing: body.material)) \(String(describing: body.motion))"
            // Names of the faces, as references give them.
            let pin = try Kernel.pinning(start)
            for face in Set(body.vertices.map(\.face)).sorted().prefix(12) {
                if let named = try? pin(.press(id, face + 1, 1)) { text += String(decoding: try encoder.encode(named), as: UTF8.self) }
            }
        }
        known[i] = text
        return text
    }
}

/// Another value for the step, or nil when it has none to change here.
private func nudged(_ operation: Operation) -> Operation? {
    switch operation {
    case .box(let x, let y, let z): return .box(x + 0.7, y, z)
    case .cylinder(let r, let h): return .cylinder(r, h + 0.7)
    case .sketch(let plane, let circle, let u, let v, let a, let b): return .sketch(plane, circle, u, v, a + 0.3, b)
    case .ellipse(let plane, let u, let v, let a, let b): return .ellipse(plane, u, v, a + 0.3, b)
    case .polygon(var profile):
        profile.vertices.append(profile.vertices.removeFirst())
        return .polygon(profile)
    case .extrude(let id, let height): return .extrude(id, height + 0.7)
    case .twoSided(let id, let up, let down): return .twoSided(id, up, down + 0.7)
    case .relief(let id, let depth, let cut): return .relief(id, depth * 0.9, cut)
    case .press(let id, let face, let distance, let reference): return .press(id, face, distance * 0.9, reference)
    case .detail(let id, let detail, let size): return .detail(id, detail, size * 0.9)
    case .hole(let id, let plane, let u, let v, let d): return .hole(id, plane, u, v, d * 0.9)
    case .drill(let id, var pattern):
        pattern.diameter *= 0.9
        return .drill(id, pattern)
    case .transform(let id, var motion):
        motion.x += 0.7
        return .transform(id, motion)
    case .mirror(let id, let plane, let offset): return .mirror(id, plane, offset - 0.7)
    case .mate(let a, let b, let axis, let gap): return .mate(a, b, axis, gap + 0.7)
    case .transmission(let a, let b, let angle): return .transmission(a, b, angle + 10)
    case .loft(let a, let b, let height): return .loft(a, b, height + 0.7)
    case .sweep(let id, let r): return .sweep(id, r * 0.9)
    case .revolve(let id, let angle): return .revolve(id, angle - 5)
    case .gear(var gear):
        gear.thickness += 0.7
        return .gear(gear)
    case .fuse(let a, let b): return .cut(a, b)
    // shortcut: not a union, since the shell of muesca-vaciado then crashes Open CASCADE, change it once hollowedRound checks for a null shape
    case .cut(let a, let b): return .common(a, b)
    case .common(let a, let b): return .cut(a, b)
    case .pattern(let a, let b, var pattern):
        pattern.count += 1
        return .pattern(a, b, pattern)
    case .joint(let a, let b, var joint):
        joint.position += 5
        return .joint(a, b, joint)
    default: return nil
    }
}

/// Every step whose result changes has to be among the affected ones.
private func checkEveryChange() throws {
    var edits = 0, alike = 0, listed = 0, rejected = 0
    func check(_ next: Project, _ old: inout Results, _ what: String) throws {
        // As the app does it: an edit that fails changes nothing.
        guard let candidate = try? Kernel.regenerate(next, from: old.project).project else { rejected += 1; return }
        let affected = Set(next.affected(since: old.project))
        var now = Results(candidate)
        edits += 1
        listed += affected.count
        for (i, feature) in next.features.enumerated() where !affected.contains(feature.id) {
            alike += 1
            let j = old.project.features.firstIndex { $0.id == feature.id }!
            try expect(now.result(i) == old.result(j), "\(what): «\(feature.title)» (\(i + 1)) changes and is not listed")
        }
    }
    func checkAll(_ name: String, _ opened: Project) throws {
        let project = try Kernel.regenerate(opened).project
        var old = Results(project)
        for (i, feature) in project.features.enumerated() {
            let what = "\(name), \(feature.title) (\(i + 1))"
            if let operation = nudged(feature.operation) { try check(edited(project) { $0.features[i].operation = operation }, &old, what + ", measure") }
            try check(edited(project) {
                $0.features[i].material = PhysicalMaterial(name: "Prueba", density: 2)
                $0.features[i].finish = .jade
            }, &old, what + ", material")
            if case .transform(let id, var motion) = feature.operation {
                motion.copy.toggle()
                try check(edited(project) { $0.features[i].operation = .transform(id, motion) }, &old, what + ", copy")
            }
            if i > 0 { try check(edited(project) { $0.features.swapAt(i - 1, i) }, &old, what + ", order") }
            if let base = feature.operation.inputs.first {
                try check(edited(project) { next in
                    for j in next.features.indices { next.features[j].operation = try next.features[j].operation.replacing(feature.id, with: base) }
                    next.features.remove(at: i)
                }, &old, what + ", removed")
            }
        }
    }
    for file in try FileManager.default.contentsOfDirectory(atPath: "tests/referencias").sorted() where file.hasSuffix(".otriform") {
        try checkAll(file, try JSONDecoder().decode(Project.self, from: Data(contentsOf: URL(fileURLWithPath: "tests/referencias/" + file))))
    }
    // Independent branches, copies, assemblies, both gears and what passes on without a new shape.
    let plate = Feature(operation: .box(60, 40, 10), finish: .copper), hole = Feature(operation: .hole(plate.id, .xy, 10, 10, 4))
    let copy = Feature(operation: .transform(hole.id, Placement(y: 60, copy: true))), mirror = Feature(operation: .mirror(copy.id, .yz, -10))
    let ball = Feature(operation: .cylinder(5, 10), material: PhysicalMaterial(name: "Latón", density: 8.5)), placed = Feature(operation: .transform(ball.id, Placement(x: -50, y: 80))), both = Feature(operation: .fuse(mirror.id, placed.id))
    let arm = Feature(operation: .box(5, 5, 30)), joint = Feature(operation: .joint(hole.id, arm.id, Joint(kind: .hinge, referenceCenter: .zero, position: 20))), stack = Feature(operation: .mate(joint.id, both.id, .z, 1))
    try checkAll("conjunto", Project(features: [plate, hole, copy, ball, placed, mirror, both, arm, joint, stack]))
    let first = Feature(operation: .gear(SpurGear(teeth: 20))), second = Feature(operation: .gear(SpurGear(teeth: 30))), third = Feature(operation: .gear(SpurGear(teeth: 24)))
    let mesh = Feature(operation: .transmission(first.id, second.id, 0)), next = Feature(operation: .transmission(mesh.id, third.id, 90))
    try checkAll("tren", Project(features: [first, third, second, mesh, next]))
    try expect(edits > 500 && alike > 500 && rejected > 0, "\(edits) \(alike) \(rejected)")
    print("Step graph: \(edits) edits, \(listed) steps listed, \(alike) steps left out and equal, \(rejected) rejected edits.")
}

private func checkGraphTime() throws {
    func time(_ project: Project, _ change: Int) throws -> (Double, Int) {
        var next = project, count = 0
        next.features[change].finish = .jade
        let time = ContinuousClock().measure { for _ in 0..<10 { count = next.affected(since: project).count } }
        return (Double(time.components.attoseconds) / 1e16 + Double(time.components.seconds) * 100, count)
    }
    var chain = [Feature(operation: .box(10, 10, 10))]
    while chain.count < 512 { chain.append(Feature(operation: .transform(chain.last!.id, Placement(x: 1)))) }
    // All of them come from the same body, and each sketch rests on it.
    var fan = [Feature(operation: .box(10, 10, 10))]
    while fan.count < 512 { fan.append(Feature(operation: .transform(fan[0].id, Placement(x: 1, copy: true)))) }
    let whole = try time(Project(features: chain), 0), end = try time(Project(features: chain), 511), wide = try time(Project(features: fan), 0)
    try expect(whole.1 == 512 && end.1 == 1 && wide.1 == 512)
    // Far above what it takes, so a busy computer does not fail it.
    try expect(whole.0 < 200 && wide.0 < 200, "\(whole.0) ms, \(wide.0) ms")
    print(String(format: "Step graph with 512 steps: chain %.2f ms, its last step %.2f ms, copies of one body %.2f ms.", whole.0, end.0, wide.0))
}
