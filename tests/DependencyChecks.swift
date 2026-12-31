import Foundation
import OtriformEngine
import simd

// Edits whose effect is not on the step below. Volumes and centers are worked out by hand.

/// Volume and center of a body, or only the volume. Plain numbers: Swift 6.4 can give an async function that keeps a SIMD3 across an await a short frame.
private typealias Solid = [Double]

@MainActor
private final class Bench {
    let name: String
    let store = Workspace()
    /// The bounds of a body give seven decimals of a coordinate.
    var tolerance = 1e-4
    /// The state before the first edit and after each one.
    var states: [Shown] = [], failures: [String] = []

    init(_ name: String) { self.name = name }

    func settle() async throws { while store.busy { try await Task.sleep(for: .milliseconds(1)) } }
    func fail(_ label: String, _ what: String) { failures.append("\(name), \(label): \(what)") }
    subscript(_ step: Feature) -> Feature { store.project.features.first { $0.id == step.id }! }

    /// The first design, one step at a time. `linked` are the steps that go to all the copies of their body.
    func build(_ steps: [Feature], linked: Set<UUID> = []) async throws {
        for step in steps {
            if !linked.contains(step.id) { store.soloStep = step.id }
            store.apply(step)
            try await settle()
            precondition(store.issue == nil && store.stops.isEmpty, "\(name), \(step.title): \(store.issue ?? "\(store.stops)")")
        }
    }

    /// Records the state. Every body has to be one of `solids`, and every solid has to be there.
    func expect(_ label: String, _ solids: [Solid], stops: [UUID: StepStop.Cause] = [:]) {
        if let issue = store.issue { fail(label, "se rechaza: \(issue)") }
        store.issue = nil
        if store.stops.mapValues(\.cause) != stops { fail(label, "se detienen \(store.stops); correcto: \(stops)") }
        let found = store.bodies.map { [$0.volume, $0.centroid.x, $0.centroid.y, $0.centroid.z] }
        var left = found
        for solid in solids {
            if let i = left.firstIndex(where: { zip($0, solid).allSatisfy { abs($0 - $1) < tolerance } }) { left.remove(at: i) }
        }
        if found.count != solids.count || !left.isEmpty { fail(label, "se ven \(found); correcto: \(solids)") }
        states.append(Shown("\(name), \(label)", store))
    }

    func edit(_ label: String, _ step: Feature, _ solids: [Solid], stops: [UUID: StepStop.Cause] = [:], _ change: (inout Feature) -> Void) async throws {
        var feature = self[step]
        change(&feature)
        store.soloStep = step.id
        store.apply(feature)
        try await settle()
        expect(label, solids, stops: stops)
    }

    func remove(_ label: String, _ step: Feature, _ solids: [Solid], stops: [UUID: StepStop.Cause] = [:]) async throws {
        store.remove(step.id)
        try await settle()
        expect(label, solids, stops: stops)
    }

    /// Back to the first state, forward again, and every state once more from nothing.
    func finish() async throws {
        for (back, expected) in states.dropLast().reversed().map({ (true, $0) }) + states.dropFirst().map({ (false, $0) }) {
            store.moveHistory(back: back)
            try await settle()
            if let wrong = try difference(Shown("", store), expected) { failures.append("\(expected.label), al \(back ? "deshacer" : "rehacer"): \(wrong)") }
        }
        for state in states { if let wrong = try difference(state, calculatedAnew(state.project)) { failures.append("\(state.label), desde cero: \(wrong)") } }
    }
}

private func face(z: Float, of body: Body) -> UInt32 {
    Dictionary(grouping: body.vertices, by: \.face).first { $0.value.allSatisfy { abs($0.z - z) < 1e-4 } }!.key + 1
}

/// The round edge with this center and radius.
private func rim(_ x: Float, _ y: Float, _ z: Float, _ radius: Float, of body: Body) -> UInt32 {
    Dictionary(grouping: body.outlines, by: \.face).first { $0.value.allSatisfy { abs($0.z - z) < 1e-3 && abs(hypot($0.x - x, $0.y - y) - radius) < 1e-3 } }!.key
}

@MainActor
func checkDependencies() async throws {
    let checks = [sharedSketch, inheritance, gears, joints, sketchOnFace, twinTurn, removal, linkedCopies, branches]
    var failures: [String] = [], edits = 0
    for check in checks {
        let bench = try await check()
        try await bench.finish()
        failures += bench.failures
        edits += bench.states.count - 1
    }
    if !failures.isEmpty { FileHandle.standardError.write(Data(("\nDependencias, \(failures.count) fallos:\n" + failures.joined(separator: "\n") + "\n").utf8)) }
    precondition(failures.isEmpty, "\(failures.count) dependency checks failed.")
    print("Dependencies: \(checks.count) designs and \(edits) edits passed.")
}

/// One sketch under two extrusions, one of them with more steps on it.
@MainActor
private func sharedSketch() async throws -> Bench {
    let bench = Bench("Boceto compartido")
    let sketch = Feature(operation: .sketch(.xy, false, 0, 0, 20, 10)), high = Feature(operation: .extrude(sketch.id, 10)), low = Feature(operation: .extrude(sketch.id, 5))
    let hole = Feature(operation: .hole(high.id, .xy, 10, 5, 4)), moved = Feature(operation: .transform(low.id, Placement(x: 100)))
    try await bench.build([sketch, high, low, hole, moved])
    let bite = 40 * Double.pi
    func drilled(_ x: Double) -> Solid { [2400 - bite, (2400 * x - bite * 10) / (2400 - bite), (2400 * 6 - bite * 5) / (2400 - bite), 5] }
    bench.expect("al empezar", [[2000 - bite, 10, 5, 5], [1000, 110, 5, 2.5]])
    try await bench.edit("20 × 12", sketch, [drilled(10), [1200, 110, 6, 2.5]]) { $0.operation = .sketch(.xy, false, 0, 0, 20, 12) }
    try await bench.edit("solo una altura", low, [drilled(10), [1920, 110, 6, 4]]) { $0.operation = .extrude(sketch.id, 8) }
    try await bench.edit("boceto movido", sketch, [drilled(15), [1920, 115, 6, 4]]) { $0.operation = .sketch(.xy, false, 5, 0, 20, 12) }
    return bench
}

/// Material and finish go down through several steps, until one has its own.
@MainActor
private func inheritance() async throws -> Bench {
    let bench = Bench("Material heredado")
    let steel = PhysicalMaterial(name: "Acero", density: 7.85), plastic = PhysicalMaterial(name: "PLA", density: 1.24)
    let block = Feature(operation: .box(10, 10, 10), finish: .copper, material: steel), hole = Feature(operation: .hole(block.id, .xy, 5, 5, 4))
    let moved = Feature(operation: .transform(hole.id, Placement(y: 20))), copy = Feature(operation: .transform(moved.id, Placement(x: 30, copy: true)))
    let other = Feature(operation: .box(10, 10, 10), material: steel), beside = Feature(operation: .transform(other.id, Placement(x: 40, y: 20)))
    let union = Feature(operation: .fuse(copy.id, beside.id))
    try await bench.build([block, hole, moved, copy, other, beside, union])
    let drilled = 1000 - 40 * Double.pi, solids: [Solid] = [[drilled, 5, 25, 5], [drilled + 1000, (drilled * 35 + 45000) / (drilled + 1000), 25, 5]]
    func dressed(_ label: String, _ first: (Finish, PhysicalMaterial?), _ second: (Finish, PhysicalMaterial?)) {
        for (step, wanted) in [(moved, first), (union, second)] {
            guard let body = bench.store.bodies.first(where: { $0.id == step.id }) else { bench.fail(label, "falta \(step.title)"); continue }
            if body.finish != wanted.0 || body.material != wanted.1 {
                bench.fail(label, "\(step.title) es \(body.finish) de \(body.material?.name ?? "nada"); correcto: \(wanted.0) de \(wanted.1?.name ?? "nada")")
            }
        }
    }
    bench.expect("al empezar", solids)
    dressed("al empezar", (.copper, steel), (.copper, steel))
    try await bench.edit("otro material en la base", block, solids) { $0.material = plastic }
    dressed("otro material en la base", (.copper, plastic), (.copper, nil))
    try await bench.edit("el mismo en la otra pieza", other, solids) { $0.material = plastic }
    dressed("el mismo en la otra pieza", (.copper, plastic), (.copper, plastic))
    try await bench.edit("otro a mitad de la cadena", hole, solids) { ($0.material, $0.finish) = (steel, .jade) }
    dressed("otro a mitad de la cadena", (.jade, steel), (.jade, nil))
    try await bench.edit("la base ya no manda", block, solids) { ($0.material, $0.finish) = (nil, .blue) }
    dressed("la base ya no manda", (.jade, steel), (.jade, nil))
    try await bench.edit("sin nada a mitad", hole, solids) { ($0.material, $0.finish) = (nil, nil) }
    dressed("sin nada a mitad", (.blue, nil), (.blue, nil))
    return bench
}

/// The teeth of the driver move the follower and what is built on it.
@MainActor
private func gears() async throws -> Bench {
    let bench = Bench("Engranajes")
    let driver = Feature(operation: .gear(SpurGear(teeth: 20))), wheel = Feature(operation: .gear(SpurGear(teeth: 30)))
    let pair = Feature(operation: .transmission(driver.id, wheel.id, 0)), hole = Feature(operation: .hole(pair.id, .xy, 40, 8, 3))
    try await bench.build([driver, wheel])
    let twenty = bench.store.bodies.first { $0.id == driver.id }!.volume, thirty = bench.store.bodies.first { $0.id == wheel.id }!.volume
    try await bench.build([pair, hole])
    let bite = 18 * Double.pi
    func drilled(_ volume: Double, at x: Double) -> Solid { [volume - bite, (volume * x - bite * 40) / (volume - bite), -8 * bite / (volume - bite), 4] }
    bench.expect("al empezar", [[twenty, 0, 0, 4], drilled(thirty, at: 37.5)])
    let larger = try Kernel.bodies(Project(features: [Feature(operation: .gear(SpurGear(teeth: 24)))]))[0].volume
    let largest = try Kernel.bodies(Project(features: [Feature(operation: .gear(SpurGear(teeth: 40)))]))[0].volume
    try await bench.edit("motriz de 24", driver, [[larger, 0, 0, 4], drilled(thirty, at: 40.5)]) { $0.operation = .gear(SpurGear(teeth: 24)) }
    try await bench.edit("conducida de 40", wheel, [[larger, 0, 0, 4], drilled(largest, at: 48)]) { $0.operation = .gear(SpurGear(teeth: 40)) }
    // The bore of the driver does not move anything.
    try await bench.edit("motriz sin eje", driver, [[larger + 72 * .pi, 0, 0, 4], drilled(largest, at: 48)]) { $0.operation = .gear(SpurGear(teeth: 24, bore: 0)) }
    return bench
}

/// A joint moves its part with the fixed one, and a second joint goes on from the first.
@MainActor
private func joints() async throws -> Bench {
    let bench = Bench("Articulaciones")
    let anchor = Feature(operation: .box(10, 10, 10)), arm = Feature(operation: .box(20, 4, 4)), tip = Feature(operation: .box(2, 2, 2))
    let hinge = Feature(operation: .joint(anchor.id, arm.id, Joint(kind: .hinge, referenceCenter: [5, 5, 5])))
    let slider = Feature(operation: .joint(hinge.id, tip.id, Joint(kind: .slider, referenceCenter: [10, 2, 2], axis: .x, position: 3, lower: 0, upper: 8)))
    try await bench.build([anchor, arm, tip, hinge, slider])
    bench.expect("al empezar", [[1000, 5, 5, 5], [320, 10, 2, 2], [8, 4, 1, 1]])
    try await bench.edit("base más alta", anchor, [[3000, 5, 5, 15], [320, 10, 2, 12], [8, 4, 1, 11]]) { $0.operation = .box(10, 10, 30) }
    try await bench.edit("giro de 90°", hinge, [[3000, 5, 5, 15], [320, 8, 10, 12], [8, 2, 9, 11]]) {
        $0.operation = .joint(anchor.id, arm.id, Joint(kind: .hinge, referenceCenter: [5, 5, 5], position: 90))
    }
    try await bench.edit("base más ancha", anchor, [[6000, 10, 5, 15], [320, 13, 10, 12], [8, 7, 9, 11]]) { $0.operation = .box(20, 10, 30) }
    return bench
}

/// The sketch and its relief go with the face, and stop without it.
@MainActor
private func sketchOnFace() async throws -> Bench {
    let bench = Bench("Boceto en una cara")
    let block = Feature(operation: .box(40, 30, 10)), knife = Feature(operation: .box(10, 40, 20)), place = Feature(operation: .transform(knife.id, Placement(x: -5, y: -5, z: 8)))
    let cut = Feature(operation: .cut(block.id, place.id))
    try await bench.build([block, knife, place, cut])
    let support = SketchSupport(body: cut.id, face: face(z: 10, of: bench.store.bodies[0]))
    let sketch = Feature(operation: .polygon(PolygonSketch(support: support, vertices: ([[-5, -5], [5, -5], [5, 5], [-5, 5]] as [SIMD2<Double>]).map { SketchVertex(position: $0) })))
    let relief = Feature(operation: .relief(sketch.id, 4, false))
    try await bench.build([sketch, relief])
    bench.expect("al empezar", [[12000 - 300 + 400]])
    try await bench.edit("corte más hondo", place, [[12000 - 600 + 400]]) { $0.operation = .transform(knife.id, Placement(x: -5, y: -5, z: 6)) }
    try await bench.edit("placa más alta", block, [[14400 - 900 + 400]]) { $0.operation = .box(40, 30, 12) }
    try await bench.edit("sin la cara", knife, [[7200, 20, 15, 3]], stops: [sketch.id: .lost, relief.id: .dependency(sketch.id)]) { $0.operation = .box(60, 40, 20) }
    try await bench.edit("con la cara otra vez", knife, [[14400 - 900 + 400]]) { $0.operation = .box(10, 40, 20) }
    return bench
}

/// Two equal rims change places when an earlier step turns the body, and nothing else tells it.
@MainActor
private func twinTurn() async throws -> Bench {
    let bench = Bench("Gemelas")
    bench.tolerance = 0.15 // the engine integrates the crossing of two cylinders
    bench.store.open(from: URL(fileURLWithPath: "tests/referencias/gemelas-giro.otriform"))
    try await bench.settle()
    let turn = bench.store.project.features.first { $0.name == "Giro" }!, border = bench.store.project.features.first { $0.name == "Borde" }!
    guard case .transform(let cylinder, _) = turn.operation else { fatalError("Not a placement") }
    let rounded = bench.store.bodies[0].volume
    precondition(abs(rounded - 47138.325544) < 0.15)
    bench.expect("al empezar", [[rounded]])
    // A round hole of 10 through the axis of a cylinder of 20 and 40.
    let n = 2000, sum = (0...n).reduce(0.0) { sum, i in
        let a = Double.pi / 2 * Double(i) / Double(n)
        return sum + (i == 0 || i == n ? 1 : i % 2 == 1 ? 4 : 2) * pow(5 * cos(a), 2) * (400 - pow(5 * sin(a), 2)).squareRoot()
    }
    let drilled = 16000 * Double.pi - 8 * sum * .pi / 2 / Double(n) / 3
    try await bench.edit("giro de 180°", turn, [[drilled]], stops: [border.id: .ambiguous]) { $0.operation = .transform(cylinder, Placement(degrees: 180)) }
    precondition(bench.store.chatContext.contains("ambiguous"))
    let json = #"[{"type":"fillet","resultRef":"\#(border.id)","target":"\#(bench.store.bodies[0].id)","edgeNumber":4,"radiusMm":1}]"#
    let repair = try JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8))
    do {
        _ = try await bench.store.proposeChat(repair, from: bench.store.chatSnapshot)
        preconditionFailure("Ambiguous edge chosen without user selection")
    } catch { precondition(error.localizedDescription.contains("ambigua") && !bench.store.hasProposal) }
    try await bench.edit("de vuelta a 0°", turn, [[rounded]]) { $0.operation = .transform(cylinder, Placement()) }
    return bench
}

/// What comes after a step that goes away stands on the body before it.
@MainActor
private func removal() async throws -> Bench {
    let bench = Bench("Quitar pasos")
    let block = Feature(operation: .box(40, 30, 10)), small = Feature(operation: .hole(block.id, .xy, 10, 15, 4)), large = Feature(operation: .hole(small.id, .xy, 25, 15, 10))
    try await bench.build([block, small, large])
    let edge = rim(25, 15, 10, 5, of: bench.store.bodies[0])
    let bevel = Feature(operation: .detail(large.id, Detail(kind: .chamfer, face: 0, edge: edge), 1)), copy = Feature(operation: .transform(bevel.id, Placement(y: 50, copy: true)))
    try await bench.build([bevel, copy])
    let bite = 40 * Double.pi, bore = 250 * Double.pi, bevelled = Double.pi * (5 + 1 / 3.0)
    bench.expect("al empezar", [[12000 - bite - bore - bevelled], [12000 - bite - bore - bevelled]])
    try await bench.remove("sin el agujero pequeño", small, [[12000 - bore - bevelled], [12000 - bore - bevelled]])
    try await bench.remove("sin el agujero del chaflán", large, [[12000, 20, 15, 5]], stops: [bevel.id: .lost, copy.id: .dependency(bevel.id)])
    try await bench.remove("sin el chaflán", bevel, [[12000, 20, 15, 5], [12000, 20, 65, 5]])
    return bench
}

/// A step on a copy goes to all of them. After that, the first body and the place of a copy change.
@MainActor
private func linkedCopies() async throws -> Bench {
    let bench = Bench("Copias enlazadas")
    let block = Feature(operation: .box(20, 20, 20)), copy = Feature(operation: .transform(block.id, Placement(x: 50, copy: true)))
    let mirror = Feature(operation: .mirror(block.id, .yz, -20)), hole = Feature(operation: .hole(copy.id, .xy, 55, 10, 4))
    try await bench.build([block, copy, mirror])
    bench.expect("sin agujero", [[8000, 10, 10, 10], [8000, 60, 10, 10], [8000, -50, 10, 10]])
    bench.store.soloStep = nil
    try await bench.build([hole], linked: [hole.id])
    let bite = 4 * Double.pi
    func three(_ height: Double, _ x: Double) -> [Solid] {
        let volume = 400 * height, left = volume - bite * height, off = 5 * bite * height / left
        return [[left, 10 + off, 10, height / 2], [left, x + 10 + off, 10, height / 2], [left, -50 - off, 10, height / 2]]
    }
    bench.expect("agujero en una copia", three(20, 50))
    try await bench.edit("base más alta", block, three(30, 50)) { $0.operation = .box(20, 20, 30) }
    let place = bench.store.project.features.first { if case .transform(_, let motion) = $0.operation { motion.copy && motion.x == 50 } else { false } }!
    try await bench.edit("copia más lejos", place, three(30, 80)) {
        guard case .transform(let source, var motion) = $0.operation else { return }
        motion.x = 80
        $0.operation = .transform(source, motion)
    }
    return bench
}

/// Two branches that share nothing, and a step that goes from one tool to another.
@MainActor
private func branches() async throws -> Bench {
    let bench = Bench("Ramas")
    let block = Feature(operation: .box(20, 20, 20)), thin = Feature(operation: .box(5, 5, 40)), thick = Feature(operation: .box(10, 10, 40)), cut = Feature(operation: .cut(block.id, thin.id))
    let bar = Feature(operation: .cylinder(5, 10)), far = Feature(operation: .transform(bar.id, Placement(x: 100)))
    try await bench.build([block, thin, thick, cut, bar, far])
    func notched(_ height: Double, _ side: Double) -> Solid {
        let volume = (400 - side * side) * height, middle = (4000 - side * side * side / 2) * height / volume
        return [volume, middle, middle, height / 2]
    }
    let round: Solid = [250 * .pi, 100, 0, 5]
    bench.expect("al empezar", [notched(20, 5), [4000, 5, 5, 20], round])
    try await bench.edit("otra herramienta", cut, [notched(20, 10), [1000, 2.5, 2.5, 20], round]) { $0.operation = .cut(block.id, thick.id) }
    // The old tool is on its own now.
    try await bench.edit("la que ya no corta", thin, [notched(20, 10), [360, 1.5, 1.5, 20], round]) { $0.operation = .box(3, 3, 40) }
    try await bench.edit("la otra rama", bar, [notched(20, 10), [360, 1.5, 1.5, 20], [90 * .pi, 100, 0, 5]]) { $0.operation = .cylinder(3, 10) }
    try await bench.edit("la que corta", block, [notched(30, 10), [360, 1.5, 1.5, 20], [90 * .pi, 100, 0, 5]]) { $0.operation = .box(20, 20, 30) }
    return bench
}
