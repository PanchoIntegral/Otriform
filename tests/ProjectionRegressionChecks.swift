import Foundation
import OtriformEngine
import simd

// QA of delivery 28-E3 (task 28.15). Lists every failure before throwing.

private typealias Hole = (u: Double, v: Double, diameter: Double)

private func rectangle(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [SIMD2<Double>] {
    [[x, y], [x+w, y], [x+w, y+h], [x, y+h]]
}

private func sketch(_ points: [SIMD2<Double>]) -> PolygonSketch {
    PolygonSketch(vertices: points.map { SketchVertex(position: $0) })
}

private func profile(_ project: Project, _ id: UUID) -> PolygonSketch {
    guard case .polygon(let found) = project.features.first(where: { $0.id == id })!.operation else { fatalError() }
    return found
}

/// A 5 mm body from `source`, and a second sketch with the projection of its top face or of one of its edges.
private func linked(_ source: PolygonSketch, hole: Hole? = nil, edge: ((FXVertex) -> Bool)? = nil)
    throws -> (project: Project, outline: UUID, sketch: UUID) {
    let outline = Feature(operation: .polygon(source))
    var steps = [outline, Feature(operation: .extrude(outline.id, 5))]
    if let hole { steps.append(Feature(operation: .hole(steps[1].id, .xy, hole.u, hole.v, hole.diameter))) }
    var project = try Kernel.regenerate(Project(features: steps)).project
    let body = project.features.last!.id
    let drawn = try Kernel.bodies(project).first { $0.id == body }!
    let from: ProjectionSource
    if let edge {
        from = .edge(Dictionary(grouping: drawn.outlines, by: \.face).filter { $0.value.allSatisfy(edge) }.keys.min()!)
    } else {
        from = .face(Dictionary(grouping: drawn.vertices, by: \.face).first { $0.value.allSatisfy { abs($0.z - 5) < 1e-3 } }!.key + 1)
    }
    var second = Feature(operation: .polygon(PolygonSketch()))
    second.operation = .polygon(try project.projecting(from, of: body, into: sketch(rectangle(200, 200, 10, 10)), at: second.id))
    project.features.append(second)
    return (try Kernel.regenerate(project).project, outline.id, second.id)
}


@MainActor
func checkProjectionRegressions() async throws {
    var failures: [String] = []
    func expect(_ ok: Bool, _ what: String) { if !ok { failures.append(what) } }
    func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { length(a - b) < 1e-6 }

    // F1: two circular holes. An entity of the projection keeps following the same hole, or the step stops.
    var holed = sketch(rectangle(0, 0, 100, 60))
    holed.openings = [[20, 30, 5], [70, 30, 8]]
    let round = try linked(holed)
    let first = profile(round.project, round.sketch).openingIDs![0]
    let source = profile(round.project, round.outline)
    for (what, written) in [("quitar el hueco A y volver a ponerlo igual", [source.openings[1], source.openings[0]]),
                            ("quitar el hueco A y añadir otro", [source.openings[1], [45, 15, 3]])] {
        var next = round.project, changed = source
        changed.removeOpening(0)
        changed.openings = [changed.openings[0], written[1]]
        next.features[0].operation = .polygon(changed)
        let result = try Kernel.regenerate(next, from: round.project)
        let after = profile(result.project, round.sketch)
        let circle = after.openings[after.openingIDs!.firstIndex(of: first)!]
        expect(result.stops[round.sketch] != nil || length(circle - [70, 30, 8]) > 1e-6,
               "F1 \(what): la entidad del hueco A sigue ahora al hueco B sin detener el paso")
    }

    // F1: the same with rectangular holes.
    var square = sketch(rectangle(0, 0, 100, 60))
    try square.addContour(rectangle(10, 10, 20, 20))
    try square.addContour(rectangle(60, 10, 20, 20))
    let flat = try linked(square)
    let before = profile(flat.project, flat.sketch)
    let point = before.vertices.first { near($0.position, [10, 10]) }!.id!
    var next = flat.project, changed = profile(flat.project, flat.outline)
    changed.removeContour(changed.contourID(changed.contours[1].lowerBound))
    try changed.addContour(rectangle(40, 40, 10, 10))
    next.features[0].operation = .polygon(changed)
    var result = try Kernel.regenerate(next, from: flat.project)
    let moved = profile(result.project, flat.sketch).vertices.first { $0.id == point }!.position
    expect(result.stops[flat.sketch] != nil || !near(moved, [60, 10]),
           "F1 huecos rectangulares: el punto del hueco A pasa al hueco B sin detener el paso")

    // F1: the same outline with its points listed from another one.
    let plate = try linked(sketch(rectangle(0, 0, 100, 60)))
    let corner = profile(plate.project, plate.sketch).vertices.first { near($0.position, [0, 0]) }!.id!
    next = plate.project
    changed = profile(plate.project, plate.outline)
    changed.removeVertex(0)
    changed.appendVertex([0, 0])
    next.features[0].operation = .polygon(changed)
    result = try Kernel.regenerate(next, from: plate.project)
    let kept = profile(result.project, plate.sketch).vertices.first { $0.id == corner }!.position
    expect(result.stops[plate.sketch] != nil || near(kept, [0, 0]),
           "F1 contorno exterior: la misma geometría cambia de esquina los puntos proyectados (\(kept))")

    // F2: an arc that crosses 180 degrees is still the same edge of the same face.
    for (from, to) in [(95.0, 105.0), (105, 95), (100, 97)] {
        for single in [false, true] {
            let rim: (FXVertex) -> Bool = { abs($0.z - 5) < 1e-3 && abs(hypot(Double($0.x) - from, Double($0.y) - 30) - 10) < 0.05 }
            let notch = try linked(sketch(rectangle(0, 0, 100, 60)), hole: (from, 30, 20), edge: single ? rim : nil)
            var moved = notch.project
            moved.features[2].operation = .hole(moved.features[1].id, .xy, to, 30, 20)
            let followed = try Kernel.regenerate(moved, from: notch.project)
            expect(followed.stops[notch.sketch] == nil,
                   "F2 \(single ? "arista" : "cara"), centro \(from) -> \(to): \(followed.stops[notch.sketch]?.message ?? "")")
        }
    }

    // A chain of projections: incremental and from nothing agree.
    let base = try linked(sketch(rectangle(0, 0, 100, 60)))
    var chain = base.project
    let middle = Feature(operation: .extrude(base.sketch, 3))
    chain.features.append(middle)
    var last = Feature(operation: .polygon(PolygonSketch()))
    let raised = try Kernel.bodies(chain).first { $0.id == middle.id }!
    let top = Dictionary(grouping: raised.vertices, by: \.face).first { $0.value.allSatisfy { abs($0.z - 3) < 1e-3 } }!.key + 1
    last.operation = .polygon(try chain.projecting(.face(top), of: middle.id, into: sketch(rectangle(300, 300, 10, 10)), at: last.id))
    chain.features += [last, Feature(operation: .extrude(last.id, 2))]
    chain = try Kernel.regenerate(chain).project
    var wider = profile(chain, base.sketch)
    for i in [1, 2] { wider.vertices[i].position.x = 230 }
    var edited = chain
    edited.features[2].operation = .polygon(wider)
    let partial = try Kernel.queue.sync { try Kernel.regenerate(edited, from: chain) }
    let full = try Kernel.regenerate(edited)
    expect(partial.stops.isEmpty && full.stops.isEmpty && partial.bodies.map(\.volume) == full.bodies.map(\.volume)
           && profile(partial.project, last.id) == profile(full.project, last.id)
           && profile(partial.project, last.id).vertices.filter { $0.construction == true }.map(\.position.x).max() == 230, "Cadena: incremental distinta de completa")

    // The document window: follow, undo, redo, save and reopen.
    let window = try linked(sketch(rectangle(0, 0, 100, 60)))
    let store = Workspace()
    func wait() async throws { while store.busy { try await Task.sleep(for: .milliseconds(10)) } }
    for feature in window.project.features { store.apply(feature); try await wait() }
    func reach() -> Double { profile(store.project, window.sketch).vertices.filter { $0.construction == true }.map(\.position.x).max() ?? 0 }
    var grown = store.project.features[0]
    var outline = profile(store.project, window.outline)
    for i in [1, 2] { outline.vertices[i].position.x = 150 }
    grown.operation = .polygon(outline)
    store.apply(grown)
    try await wait()
    expect(reach() == 150, "Ventana: la proyección no sigue la edición (\(reach()))")
    store.moveHistory(back: true)
    try await wait()
    expect(reach() == 100, "Ventana: deshacer no devuelve la proyección (\(reach()))")
    store.moveHistory(back: false)
    try await wait()
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    store.save(to: file)
    try await wait()
    let reopened = Workspace()
    reopened.open(from: file)
    while reopened.busy { try await Task.sleep(for: .milliseconds(10)) }
    expect(reach() == 150 && reopened.project.schemaVersion == Project.currentVersion
           && profile(reopened.project, window.sketch) == profile(store.project, window.sketch) && reopened.stops.isEmpty,
           "Ventana: rehacer, guardar y reabrir")

    if !failures.isEmpty {
        throw CADFailure.message("QA 28.15:\n" + failures.joined(separator: "\n"))
    }
    print("QA 28.15 regressions passed.")
}
