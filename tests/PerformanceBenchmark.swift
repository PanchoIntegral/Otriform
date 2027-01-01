import Foundation
import OtriformEngine
import simd

// Times of the sketcher and the 3D paths (phase 28, section 9, agent M). Histories are in RegenerationBenchmark.swift.
//   OTRIFORM_BENCH=boceto workspace-check [grupo]     grupo: solver, huecos, contornos, splines, trayectorias; all without one
//   OTRIFORM_BENCH_ROUNDS sets the rounds (11).

private let rounds = Int(ProcessInfo.processInfo.environment["OTRIFORM_BENCH_ROUNDS"] ?? "") ?? 11

private func load() -> String {
    var values = [0.0, 0, 0]
    getloadavg(&values, 3)
    return values.map { String(format: "%.2f", $0) }.joined(separator: " ")
}

/// Median and range of `action`, which gets the round so that no cache answers twice.
private func time(_ label: String, _ action: (Int) throws -> Void) rethrows {
    var values: [Double] = []
    for round in 0..<rounds {
        let start = DispatchTime.now().uptimeNanoseconds
        try action(round)
        values.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        if values.reduce(0, +) > 20_000 { break }
    }
    values.sort()
    print("\(label.padding(toLength: 52, withPad: " ", startingAt: 0))"
        + String(format: "%10.3f ms  [%.3f, %.3f]  n %d", values[values.count / 2], values[0], values.last!, values.count))
}

private func distance(_ sketch: PolygonSketch, _ a: Int, _ b: Int) -> SketchConstraint {
    SketchConstraint(kind: .distance, refs: [sketch.vertices[a].id!, sketch.vertices[b].id!],
                     value: length(sketch.vertices[a].position - sketch.vertices[b].position))
}

/// A regular polygon of `n` vertices with `constraints` distances between them and `holes` circles inside.
private func profile(_ n: Int, constraints: Int, holes: Int = 0) -> PolygonSketch {
    var sketch = PolygonSketch.regular(n, radius: 200)
    if holes > 0 { sketch.openings = (0..<holes).map { SIMD3(Double($0 % 8) * 30 - 105, Double($0 / 8) * 30 - 45, 6) } }
    var list: [SketchConstraint] = [], skip = 1
    while list.count < constraints {
        for i in 0..<n where list.count < constraints { list.append(distance(sketch, i, (i + skip) % n)) }
        skip += 1
    }
    sketch.constraints = list.isEmpty ? nil : list
    return sketch
}

private func project(_ sketch: PolygonSketch, regions: Bool = false) -> Project {
    let base = Feature(operation: .polygon(sketch))
    var solid = Feature(operation: .extrude(base.id, 5))
    if regions { solid.regions = sketch.regionChoices }
    return Project(features: [base] + solid.perRegion)
}

/// Regions as the panel asks for them, the first regeneration, and the one after editing the sketch.
private func build(_ name: String, _ sketch: PolygonSketch, regions: Bool = false, edit: (inout PolygonSketch, Int) throws -> Void) throws {
    time("\(name) · regiones (hilo principal)") { _ in _ = sketch.regionChoices }
    let whole = project(sketch, regions: regions)
    var shown = whole
    try time("\(name) · extruir desde cero") { _ in
        Kernel.forget()
        let result = try Kernel.queue.sync { try Kernel.regenerate(whole) }
        precondition(result.stops.isEmpty, "\(name): \(result.stops)")
        shown = result.project
    }
    try time("\(name) · editar y regenerar") { round in
        var edited = sketch
        try edit(&edited, round)
        var next = shown
        next.features[0].operation = .polygon(edited)
        let result = try Kernel.queue.sync { try Kernel.regenerate(next, from: shown) }
        precondition(result.stops.isEmpty, "\(name): \(result.stops)")
    }
}

private func solver() throws {
    for (n, holes, count) in [(32, 0, 32), (64, 0, 64), (128, 0, 128), (128, 0, 384), (128, 32, 512)] {
        var sketch = profile(n, constraints: count, holes: holes)
        // Free of one side, or a drag has nowhere to go.
        if count == n { sketch.constraints!.removeLast() }
        let name = "\(n) v, \(sketch.constraints!.count) distancias\(holes > 0 ? ", \(holes) huecos" : "")"
        try time("\(name) · comprobar y resolver sin cambios") { _ in var next = sketch; try next.solveRelations() }
        var failed = 0
        time("\(name) · arrastre") { round in
            var next = sketch
            do { try next.move(n / 2, to: sketch.vertices[n / 2].position + SIMD2(0.2, 0.1) * Double(round + 1)) }
            catch { failed += 1 }
        }
        if failed > 0 { print("    (\(failed) arrastres rechazados)") }
        time("\(name) · diagnóstico") { _ in precondition(sketch.diagnose().converged) }
        var broken = sketch
        var twice = broken.constraints![0]
        (twice.id, twice.value) = (UUID(), twice.value! * 3)
        broken.constraints![broken.constraints!.count - 1] = twice
        time("\(name) · diagnóstico incompatible") { _ in precondition(broken.diagnose().freedom == nil) }
        time("\(name) · resolver incompatible") { _ in
            var next = broken
            precondition((try? next.solveRelations()) == nil)
        }
    }
}

private func holes() throws {
    for n in [32, 128] {
        let sketch = profile(n, constraints: 0, holes: 32)
        try build("32 huecos, \(n) v", sketch) { next, round in
            var circles = next.openings
            circles[0].z += 0.01 * Double(round + 1)
            next.openings = circles
            try next.solveRelations()
        }
    }
}

private func contours() throws {
    // 32 squares side by side: 128 vertices, each its own region and body.
    var squares = PolygonSketch()
    for i in 0..<32 {
        let x = Double(i % 8) * 20, y = Double(i / 8) * 20
        let contour: UUID? = i == 0 ? nil : UUID()
        squares.vertices += [[0, 0], [10, 0], [10, 10], [0, 10]].map { SketchVertex(position: SIMD2(x, y) + $0, contour: contour) }
    }
    try build("32 contornos, 128 v", squares, regions: true) { next, round in next.vertices[2].position.x += 0.01 * Double(round + 1) }
}

private func splines() throws {
    for n in [16, 32, 64, 128] {
        var sketch = PolygonSketch()
        // A wavy closed curve of radius 100 ± 3; the vertex takes one of the points.
        try sketch.addSpline((0..<n).map { i in
            let a = 2 * Double.pi * Double(i) / Double(n)
            return SIMD2(cos(a), sin(a)) * (i % 2 == 0 ? 100 : 103)
        }, closed: true)
        time("spline \(n) · evaluar para dibujar") { _ in precondition(!sketch.samples(side: 0, count: max(64, 8 * n)).isEmpty) }
        time("spline \(n) · punto más cercano") { _ in _ = sketch.nearest(side: 0, to: [50, 50]) }
        try time("spline \(n) · arrastre de un punto") { round in
            var next = sketch
            try next.moveSplinePoint(0, n / 2, to: sketch.vertices[0].spline!.points[n / 2] * (1 + 0.0005 * Double(round + 1)))
            try next.solveRelations()
        }
        time("spline \(n) · diagnóstico") { _ in _ = sketch.diagnose() }
        try build("spline \(n)", sketch) { next, round in
            try next.moveSplinePoint(0, 0, to: next.vertices[0].spline!.points[0] * (1 + 0.0005 * Double(round + 1)))
        }
    }
}

private func paths() throws {
    func course(_ n: Int, spline: Bool) throws -> Path3D {
        // A rising helix; with a spline, the same points shape one single side.
        let at = (0..<n).map { i in
            let a = Double(i) * .pi / 8
            return SIMD3(cos(a) * 80, sin(a) * 80, Double(i) * 4)
        }
        guard spline else { return try Path3D(points: at.map { Path3DPoint(position: $0) }) }
        var result = try Path3D(points: [at[0], at[n - 1]].map { Path3DPoint(position: $0) })
        for k in 1..<(n - 1) { try result.insertControl(at[k], side: 0, at: k - 1) }
        return result
    }
    for (n, spline) in [(8, false), (32, false), (128, false), (8, true), (32, true), (128, true)] {
        let name = "trayectoria \(n) \(spline ? "spline" : "rectas")", path = try course(n, spline: spline)
        let last = path.points.count - 1
        func moved(_ round: Int) throws -> Path3D {
            var next = path
            try next.movePoint(last, to: path.points[last].position + SIMD3(0, 0, 0.1 * Double(round + 1)))
            return next
        }
        try time("\(name) · mover un punto") { _ = try moved($0) }
        let line = Feature(operation: .path3D(path)), tube = Feature(operation: .sweep(line.id, 2))
        let whole = Project(features: [line, tube])
        var shown = whole, stop = ""
        try time("\(name) · barrer desde cero") { _ in
            Kernel.forget()
            let result = try Kernel.queue.sync { try Kernel.regenerate(whole) }
            stop = result.stops.isEmpty ? "" : "\(result.stops)"
            shown = result.project
        }
        // A corner the engine cannot mitre stops the sweep: there is nothing to update then.
        if !stop.isEmpty { print("    (barrido rechazado: \(stop))"); continue }
        try time("\(name) · editar y actualizar") { round in
            var next = shown
            next.features[0].operation = .path3D(try moved(round))
            _ = try Kernel.queue.sync { try Kernel.regenerate(next, from: shown) }
        }
    }
}

func runSketchBenchmark() throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let only = CommandLine.arguments.dropFirst().first
    print("boceto · carga \(load())")
    // Loads Open CASCADE, so that it does not count.
    _ = try Kernel.queue.sync { try Kernel.regenerate(Project(features: [Feature(operation: .box(1, 1, 1))])) }
    for (name, group) in [("solver", solver), ("huecos", holes), ("contornos", contours), ("splines", splines), ("trayectorias", paths)]
    where only == nil || only == name {
        print("== \(name) · carga \(load())")
        try group()
    }
    print("Carga al terminar \(load())")
}
