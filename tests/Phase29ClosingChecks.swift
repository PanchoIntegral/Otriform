import Foundation
import simd

/// Phase 29, task 29.29: one part that uses every delivery, changed, broken, repaired, reopened and exported.
@MainActor
func checkPhase29Closing() async throws {
    func expect(_ condition: Bool, _ message: String) { precondition(condition, "Cierre de la 29: \(message)") }
    func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.05) -> Bool { abs(a - b) <= tolerance }
    func open(_ project: Project) throws -> (project: Project, bodies: [Body], stops: [UUID: StepStop]) { try Kernel.regenerate(project) }
    func volumes(_ bodies: [Body]) -> [Double] { bodies.map(\.volume).sorted() }
    func same(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { near($0, $1, 1e-6 * $1 + 0.001) } }

    var box = Feature(operation: .box(100, 60, 20))
    box.formulas = ["width": "ancho"]
    let plain = try Kernel.bodies(Project(features: [Feature(operation: .box(100, 60, 20))]))[0]
    let low = SIMD3<Double>(plain.minimum)
    let bottom = plain.faceNumbers.first { plain.face($0)!.normal.z < -0.9 }!
    var tilt = Detail(kind: .draft, face: bottom, edge: 0)
    tilt.walls = plain.walls(beside: bottom).map { Wall(face: $0) }
    let draft = Feature(operation: .detail(box.id, tilt, 3))

    var project = Project(features: [box, draft])
    project.variables = "ancho = 100 mm"
    var made = try open(project)
    let drafted = made.bodies[0]
    let top = drafted.faceNumbers.first { drafted.face($0)!.normal.z > 0.9 }!
    var trace = PolygonSketch(openPath: true, vertices: [[-30, 10], [30, 10]].map { SketchVertex(position: $0) })
    trace.plane = .xy
    let path = Feature(operation: .polygon(trace))
    var wall = Detail(kind: .rib, face: top, edge: 0)
    (wall.path, wall.second) = (path.id, 5)
    let rib = Feature(operation: .detail(draft.id, wall, 2))

    func rounded(_ kind: DetailKind, _ previous: Feature, at point: SIMD3<Double>, _ size: Double, in project: inout Project) throws -> Feature {
        let body = try open(project).bodies.last!
        let edge = body.nearestEdge(to: SIMD3<Float>(point), within: 0.5)!
        let step = Feature(operation: .detail(previous.id, Detail(kind: kind, face: 0, edge: edge), size))
        project.features.append(step)
        return step
    }
    project.features += [path, rib]
    let chamfer = try rounded(.chamfer, rib, at: low + [50, 0, 0], 2, in: &project)
    let fillet = try rounded(.fillet, chamfer, at: low + [50, 60, 0], 2, in: &project)
    let seed = Feature(operation: .hole(fillet.id, .xy, low.x + 20, low.y + 20, 6))
    var spread = Distribution()
    (spread.count, spread.spacing) = (4, 20)
    let holes = Feature(operation: .featurePattern(seed: seed.id, distribution: spread))
    project.features += [seed, holes]
    let rim = try rounded(.chamfer, holes, at: low + [80, 23, 20], 0.5, in: &project)

    // A duct and a transition, as bodies of their own.
    var section = PolygonSketch(vertices: [[0, 0], [8, 0], [8, 5], [0, 5]].map { SketchVertex(position: $0) })
    section.plane = .yz
    let profile = Feature(operation: .polygon(section))
    let course = Feature(operation: .path3D(try Path3D(points: [[0, 100, 0], [100, 100, 0]].map { Path3DPoint(position: $0) })))
    let duct = Feature(operation: .profileSweep(section: SectionUse(sketch: profile.id), path: course.id))
    let mouths = [5.0, 10].map { h in
        Feature(operation: .polygon(PolygonSketch(vertices: [[-h, -h], [h, -h], [h, h], [-h, h]].map { SketchVertex(position: $0) })))
    }
    let funnel = Feature(operation: .guidedLoft(sections: [SectionUse(sketch: mouths[0].id, offset: 50), SectionUse(sketch: mouths[1].id, offset: 65)], guides: []))
    project.features += [profile, course, duct] + mouths + [funnel]
    made = try open(project)
    expect(made.stops.isEmpty && made.bodies.count == 3, "whole part \(made.stops.values.map(\.message)) \(made.bodies.count)")
    let whole = volumes(made.bodies)
    expect(near(whole[0], 40 * 100, 0.01) || near(whole[1], 4000, 0.01), "the duct \(whole)")

    // The base gets wider, through two configurations, and comes back.
    var configured = try made.project.configured(.create("Ancha"))
    configured = try configured.configured(.create("Estrecha"))
    configured = try configured.configured(.activate("Ancha"))
    configured.variables = "ancho = 120 mm"
    let wide = try Kernel.regenerate(configured, from: made.project)
    expect(wide.stops.isEmpty && volumes(wide.bodies).last! > whole.last! + 20 * 60 * 19, "wider \(wide.stops.values.map(\.message))")
    let full = try open(wide.project)
    expect(same(volumes(full.bodies), volumes(wide.bodies)), "incremental and full")
    let narrow = try Kernel.regenerate(try wide.project.configured(.activate("Estrecha")), from: wide.project)
    expect(narrow.stops.isEmpty && same(volumes(narrow.bodies), whole), "back to the narrow one")

    // The original hole goes and comes back.
    var quiet = made.project
    let at = quiet.features.firstIndex { $0.id == seed.id }!
    quiet.features[at].suppressed = true
    let without = try Kernel.regenerate(quiet, from: made.project)
    let part = try open(Project(features: Array(quiet.features.prefix(at)), variables: quiet.variables)).bodies.last!.volume
    expect(without.stops.isEmpty && volumes(without.bodies).contains { near($0, part) }, "suppressed")
    var back = without.project
    back.features[at].suppressed = nil
    let again = try Kernel.regenerate(back, from: without.project)
    expect(again.stops.isEmpty && same(volumes(again.bodies), whole), "reactivated")
    // Four holes of radius 3, and the 0.5 mm chamfer on the rim of the last one: a ring of triangular section.
    expect(near(part - whole.last!, 4 * .pi * 9 * 20 + 0.125 * 2 * .pi * (3 + 0.5 / 3), 0.01), "four holes \(part - whole.last!)")

    // A hole less takes the chamfered rim with it, and the chamfer is repaired on another.
    var fewer = made.project
    var three = spread
    three.count = 3
    fewer.features[fewer.features.firstIndex { $0.id == holes.id }!].operation = .featurePattern(seed: seed.id, distribution: three)
    let lost = try Kernel.regenerate(fewer, from: made.project)
    expect(lost.stops[rim.id]?.cause == .lost, "lost rim \(lost.stops.values.map(\.message))")
    let shown = try open(Project(features: Array(lost.project.features.prefix { $0.id != rim.id }), variables: lost.project.variables)).bodies.last!
    let other = shown.nearestEdge(to: SIMD3<Float>(low + [60, 23, 20]), within: 0.5)!
    let stopped = lost.project.features.first { $0.id == rim.id }!
    let mended = stopped.repaired(body: holes.id, face: nil, edge: other)!
    var repaired = lost.project
    repaired.features[repaired.features.firstIndex { $0.id == rim.id }!] = mended
    let fixed = try open(repaired)
    expect(fixed.stops.isEmpty, "repaired \(fixed.stops.values.map(\.message))")

    // Reopened and exported it measures the same.
    let read = try JSONDecoder().decode(Project.self, from: try JSONEncoder().encode(fixed.project))
    let reopened = try open(read)
    expect(same(volumes(reopened.bodies), volumes(fixed.bodies)), "reopened")
    for body in reopened.bodies {
        let file = try Kernel.export(read, body: body.id, stl: false, deflection: 0.05)
        let imported = try Kernel.bodies(Project(features: [Feature(operation: .imported(try Kernel.importSTEP(file)))]))[0]
        expect(near(imported.volume, body.volume, 1e-5 * body.volume), "STEP \(imported.volume) \(body.volume)")
    }
    print("Phase 29 closing case: whole part, configurations, suppression, repair, reopening and STEP passed.")
    if ProcessInfo.processInfo.environment["OTRIFORM_MEASURE"] != nil { try measurePhase29() }
}

/// Task 29.28: median and slowest of five runs after a first one that does not count.
@MainActor
private func measurePhase29() throws {
    func timed(_ name: String, _ work: () throws -> Void) rethrows {
        try work()
        let runs = try (0..<5).map { _ in
            let started = Date()
            try work()
            return -started.timeIntervalSinceNow
        }.sorted()
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        print(String(format: "MEDIDA %@: mediana %.3f s, máximo %.3f s, memoria máxima %.0f MB", name, runs[2], runs[4], Double(usage.ru_maxrss) / 1_048_576))
    }
    let plate = Feature(operation: .box(100, 60, 10))
    let low = SIMD3<Double>(try Kernel.bodies(Project(features: [plate]))[0].minimum)
    let seed = Feature(operation: .hole(plate.id, .xy, low.x + 5, low.y + 30, 0.5))
    func pattern(_ count: Int, _ spacing: Double, on id: UUID = UUID()) -> Feature {
        var spread = Distribution()
        (spread.count, spread.spacing) = (count, spacing)
        return Feature(id: id, operation: .featurePattern(seed: seed.id, distribution: spread))
    }
    for count in [2, 32, 128] {
        let project = Project(features: [plate, seed, pattern(count, 0.7)])
        try timed("patrón de \(count), completo") { _ = try Kernel.regenerate(project) }
        // What a preview costs: only the spacing changes.
        let shown = try Kernel.queue.sync { try Kernel.regenerate(project).project }
        var other = shown, step = 0.0
        try timed("patrón de \(count), vista previa") {
            step += 0.001
            other.features[2] = pattern(count, 0.7 + step, on: shown.features[2].id)
            try Kernel.queue.sync { _ = try Kernel.regenerate(other, from: shown) }
        }
        print("MEDIDA patrón de \(count): pasos recalculados en la vista previa \(Kernel.queue.sync { Kernel.made.count })")
    }
    // 512 steps: the plate, a hole, its pattern and 509 moves.
    var features = [plate, seed, pattern(32, 0.7)]
    while features.count < 512 { features.append(Feature(operation: .transform(features.last!.id, Placement(x: 0.001)))) }
    let long = Project(features: features)
    try timed("historial de 512 pasos, completo") { _ = try Kernel.regenerate(long) }
    let shown = try Kernel.queue.sync { try Kernel.regenerate(long).project }
    var edited = shown, move = 0.001
    try timed("historial de 512 pasos, editar el último") {
        move += 0.001
        edited.features[511] = Feature(id: shown.features[511].id, operation: .transform(shown.features[510].id, Placement(x: move)))
        try Kernel.queue.sync { _ = try Kernel.regenerate(edited, from: shown) }
    }
    print("MEDIDA historial de 512 pasos: recalculados al editar el último \(Kernel.queue.sync { Kernel.made.count })")
}
