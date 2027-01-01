import Foundation
import OtriformEngine
import simd

// QA of delivery 28-E5 (task 28.25). Lists every failure before throwing.

private typealias P = SIMD3<Double>

private func course(_ positions: [P]) throws -> Path3D { try Path3D(points: positions.map { Path3DPoint(position: $0) }) }

private func tube(_ path: Path3D, _ radius: Double) -> [Feature] {
    let line = Feature(operation: .path3D(path))
    return [line, Feature(operation: .sweep(line.id, radius))]
}

/// A spline that leaves every plane and goes smoothly into a straight side.
private func spatial() throws -> Path3D {
    var path = try course([[0, 0, 0], [60, 0, 0], [60, 40, 30]])
    try path.insertControl([20, 10, 8], side: 0, at: 0)
    try path.insertControl([40, -6, 14], side: 0, at: 1)
    try path.setTangent(1, true)
    return path
}

func checkPath3DRegressions() throws {
    var failures: [String] = []
    func check(_ condition: Bool, _ what: @autoclosure () -> String) { if !condition { failures.append(what()) } }
    func volume(_ features: [Feature]) throws -> Double {
        let result = try Kernel.regenerate(Project(features: features))
        guard result.stops.isEmpty, result.bodies.count == 1, result.bodies[0].isClosedMesh() else {
            throw CADFailure.message("cuerpo no válido: \(result.stops) \(result.bodies.count)")
        }
        return result.bodies[0].volume
    }
    func run(_ name: String, _ body: () throws -> Void) {
        do { try body() } catch { failures.append("\(name): \(error.localizedDescription)") }
    }

    // A flat path in space gives the same body as the sweep of a sketch.
    let flat: [SIMD2<Double>] = [[0, 0], [50, 0], [50, 40], [90, 60]]
    for plane in Plane.allCases {
        run("plano \(plane.title)") {
            let drawn = Feature(operation: .polygon(PolygonSketch(openPath: true, plane: plane, vertices: flat.map { SketchVertex(position: $0) })))
            let old = try volume([drawn, Feature(operation: .sweep(drawn.id, 3))])
            let new = try volume(tube(course(flat.map { plane == .xy ? [$0.x, $0.y, 0] : plane == .xz ? [$0.x, 0, $0.y] : [0, $0.x, $0.y] }), 3))
            check(abs(old - new) < 1e-6 * old, "plano \(plane.title): \(old) y \(new)")
        }
    }

    // Turned, moved or travelled backwards, it is the same body.
    run("orientación") {
        let path = try spatial(), size = try volume(tube(path, 2))
        let turn = simd_quatd(angle: 1.1, axis: normalize(P(1, 2, 3)))
        func moved(_ p: P) -> P { turn.act(p) + P(-30, 12, 55) }
        let turned = try Path3D(points: path.points.map {
            var point = $0
            point.position = moved(point.position)
            if let spline = point.spline { point.spline!.points = spline.points.map(moved) }
            return point
        })
        let after = try volume(tube(turned, 2))
        check(abs(after - size) < 1e-5 * size, "girada: \(size) y \(after)")
        var back = try course(path.points.reversed().map(\.position))
        try back.setSpline(1, Path3DSpline(points: path.points[0].spline!.points.reversed()))
        try back.setTangent(1, true)
        let reverse = try volume(tube(back, 2))
        check(abs(reverse - size) < 1e-5 * size, "al revés: \(size) y \(reverse)")
    }

    // Two parallel runs 10 mm apart: they fit below radius 5 and meet above it.
    run("hueco entre tramos") {
        let bend = try course([[0, 0, 0], [60, 0, 0], [60, 10, 0], [0, 10, 0]])
        _ = try volume(tube(bend, 4.8))
        check((try? volume(tube(bend, 5.2))) == nil, "se aceptó un tubo que se toca a sí mismo")
    }

    // What takes a closed profile refuses a path, and says so.
    run("usos ajenos") {
        let line = Feature(operation: .path3D(try spatial())), other = Feature(operation: .sketch(.xy, true, 0, 0, 5, 5))
        for operation in [Operation.extrude(line.id, 5), .revolve(line.id, 90), .loft(line.id, other.id, 10)] {
            do {
                let result = try Kernel.regenerate(Project(features: [line, other, Feature(operation: operation)]))
                check(!result.stops.isEmpty, "se aceptó \(operation)")
            } catch { check(!error.localizedDescription.isEmpty, "sin mensaje") }
        }
    }

    // A variable in the radius, and a configuration, drive the sweep.
    run("fórmula") {
        var features = tube(try course([[0, 0, 0], [0, 0, 100]]), 1)
        features[1].formulas = ["radius": "r"]
        for radius in [2.0, 3] {
            var project = Project(features: features)
            project.variables = "r = \(Int(radius)) mm"
            let size = try Kernel.regenerate(project).bodies[0].volume
            check(abs(size - .pi * radius * radius * 100) < 1e-3, "fórmula: \(size)")
        }
    }

    // Joined to a flange, rounded and sent as STEP, it comes back the same.
    run("operaciones y STEP") {
        var features = tube(try course([[0, 0, 0], [0, 0, 40], [30, 0, 60]]), 4)
        let flange = Feature(operation: .cylinder(12, 5))
        let joined = Feature(operation: .fuse(features[1].id, flange.id))
        features += [flange, joined]
        let size = try volume(features), project = Project(features: features)
        check(size > 12 * 12 * 5 * .pi, "unión: \(size)")
        let data = try Kernel.export(project, body: joined.id, stl: false, deflection: 0.05)
        let back = try Kernel.bodies(Project(features: [Feature(operation: .imported(try Kernel.importSTEP(data)))]))[0]
        check(abs(back.volume - size) < 1e-4 * size, "STEP: \(size) y \(back.volume)")
        let bare = tube(try spatial(), 2), whole = try volume(bare)
        let step = try Kernel.export(Project(features: bare), body: bare[1].id, stl: false, deflection: 0.05)
        let read = try Kernel.bodies(Project(features: [Feature(operation: .imported(try Kernel.importSTEP(step)))]))[0]
        check(abs(read.volume - whole) < 1e-3 * whole && read.isClosedMesh(), "STEP con spline: \(whole) y \(read.volume)")
    }

    // A step built on the end of the tube stays there when the path changes, and a new point before it is not that end.
    run("referencia") {
        var features = tube(try course([[0, 0, 0], [0, 0, 40], [30, 0, 40]]), 4)
        let first = try Kernel.regenerate(Project(features: features))
        func far(_ body: Body) -> UInt32 {
            Dictionary(grouping: body.vertices, by: \.face).first { $0.value.allSatisfy { $0.x > 29.9 } }!.key + 1
        }
        let longer = Feature(operation: .press(features[1].id, far(first.bodies[0]), 10))
        features.append(longer)
        var project = try Kernel.regenerate(Project(features: features)).project
        guard case .path3D(var path) = project.features[0].operation else { return }
        try path.insertPoint([0, 0, 20], at: 1)
        try path.movePoint(3, to: [50, 0, 40])
        project.features[0].operation = .path3D(path)
        let result = try Kernel.regenerate(project)
        check(result.stops.isEmpty, "la cara del extremo se perdió: \(result.stops)")
        check(result.bodies.first.map { abs($0.maximum.x - 60) < 0.01 } == true, "se extruyó otra cara: \(result.bodies.map(\.maximum))")
    }

    // Edits one after another with what was kept give what a whole calculation gives.
    run("incremental") {
        var random = SystemRandom(seed: 28)
        var shown = Project(features: tube(try spatial(), 2) + [Feature(operation: .box(10, 10, 10))])
        shown = try Kernel.regenerate(shown).project
        var accepted = 0
        for round in 0..<60 {
            guard case .path3D(var path) = shown.features[0].operation else { return }
            func near(_ p: P) -> P { p + P(random.next(), random.next(), random.next()) * 6 }
            let i = Int(abs(random.next()) * Double(path.points.count)) % path.points.count
            switch round % 4 {
            case 0: try? path.movePoint(i, to: near(path.points[i].position))
            case 1: try? path.insertPoint(near((path.points[max(0, i-1)].position + path.points[i].position) / 2), at: i)
            case 2: if path.points.count > 3 { try? path.removePoint(i) }
            default: if let p = path.points[0].spline?.points.first { try? path.moveControl(side: 0, 0, to: near(p)) }
            }
            var next = shown
            next.features[0].operation = .path3D(path)
            let quick = Result { try Kernel.queue.sync { try Kernel.regenerate(next, from: shown) } }
            Kernel.forget()
            let whole = Result { try Kernel.queue.sync { try Kernel.regenerate(next, from: shown) } }
            switch (quick, whole) {
            case (.success(let a), .success(let b)):
                check(a.bodies.map(\.id) == b.bodies.map(\.id) && zip(a.bodies, b.bodies).allSatisfy { abs($0.volume - $1.volume) < 1e-9 * $1.volume },
                      "edición \(round): \(a.bodies.map(\.volume)) y \(b.bodies.map(\.volume))")
                check(a.bodies.allSatisfy { $0.isClosedMesh() }, "edición \(round): malla abierta")
                (shown, accepted) = (a.project, accepted + 1)
            case (.failure, .failure): break
            default: failures.append("edición \(round): solo uno de los dos cálculos la acepta")
            }
        }
        check(accepted > 20, "solo \(accepted) ediciones aceptadas")
        print("Path3D incremental: \(accepted) of 60 edits accepted.")
    }

    guard failures.isEmpty else { throw CADFailure.message("28-E5:\n" + failures.joined(separator: "\n")) }
    print("Path3D regressions passed.")
}

/// The same numbers on every run, from -1 to 1.
private struct SystemRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53) * 2 - 1
    }
}
