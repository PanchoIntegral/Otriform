import Foundation
import simd

// QA of delivery 28-E2 (task 28.10). Lists every failure before throwing.

private func rectangle(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [SIMD2<Double>] {
    [[x, y], [x+w, y], [x+w, y+h], [x, y+h]]
}

private func sketch(_ points: [SIMD2<Double>]) -> PolygonSketch {
    PolygonSketch(vertices: points.map { SketchVertex(position: $0) })
}

@MainActor
func checkContourRegressions() async throws {
    var failures: [String] = []
    func expect(_ ok: Bool, _ what: String) { if !ok { failures.append(what) } }
    func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
    func extrusions(_ profile: PolygonSketch, _ regions: [[UUID]?]) throws -> (bodies: [Body], stops: [UUID: StepStop], steps: [Feature]) {
        let outline = Feature(operation: .polygon(profile))
        let steps = regions.map { Feature(operation: .extrude(outline.id, 10), regions: $0) }
        let result = try Kernel.regenerate(Project(features: [outline] + steps))
        return (result.1, result.2, steps)
    }

    // Six nested squares: three rings, whichever is chosen.
    var nested = sketch(rectangle(0, 0, 100, 100))
    for k in 1...5 { let d = Double(k) * 8; try nested.addContour(rectangle(d, d, 100 - 2*d, 100 - 2*d)) }
    let rings = nested.regionChoices
    expect(rings.count == 3, "Anidamiento: \(rings.count) regiones, no 3")
    let made = try extrusions(nested, rings.map { [$0] })
    expect(made.bodies.map { $0.volume.rounded() } == [29440, 19200, 8960], "Anidamiento: \(made.bodies.map(\.volume))")

    // Boundaries that touch or cross are refused; a visible gap is not touching.
    for second in [rectangle(100, 60, 10, 10), [[100, 30], [110, 20], [110, 40]], rectangle(100, 0, 10, 60),
                   rectangle(0, 0, 100, 60), [[0, 30], [10, 20], [10, 40]], rectangle(90, 10, 20, 10),
                   [[200, 0], [210, 10], [210, 0], [200, 10]]] {
        var profile = sketch(rectangle(0, 0, 100, 60))
        try profile.addContour(second)
        expect((try? extrusions(profile, [nil])) == nil, "Se acepta el contorno \(second)")
    }
    var apart = sketch(rectangle(0, 0, 100, 60))
    try apart.addContour(rectangle(100.002, 0, 10, 60))
    expect(apart.regionChoices.count == 2, "Holgura de 0,002 mm: no hay 2 regiones")

    // Trim and extend on the second contour, with a constraint between contours.
    var cut = sketch(rectangle(0, 0, 40, 40))
    try cut.addContour(rectangle(10, 10, 10, 10))
    cut.constraints = [SketchConstraint(kind: .horizontal, refs: [cut.vertices[0].id!, cut.vertices[4].id!])]
    try cut.solveRelations()
    try cut.trimCorner(6, distance: 2)
    try cut.validate()
    let trimmed = try extrusions(cut, [nil]).bodies.first?.volume ?? 0
    try cut.extendCorner(6)
    try cut.validate()
    let restored = try extrusions(cut, [nil]).bodies.first?.volume ?? 0
    expect(cut.vertices.count == 8 && trimmed > restored, "Recortar y extender el segundo contorno: \(trimmed) / \(restored)")

    // The document window: several regions, one undo step, save, reopen and repair.
    var two = sketch(rectangle(0, 0, 100, 60))
    let small = try two.addContour(rectangle(200, 0, 10, 10))
    var profile = Feature(operation: .polygon(two))
    let store = Workspace()
    func wait() async throws { while store.busy { try await Task.sleep(for: .milliseconds(10)) } }
    store.apply(profile)
    try await wait()
    store.apply(Feature(operation: .extrude(profile.id, 10), regions: two.regionChoices))
    try await wait()
    expect(store.bodies.count == 2 && store.project.features.count == 3, "Dos regiones: \(store.bodies.count) cuerpos")
    store.moveHistory(back: true)
    try await wait()
    expect(store.bodies.isEmpty && store.project.features.count == 1, "Deshacer no quita las dos operaciones a la vez")
    store.moveHistory(back: false)
    try await wait()
    let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(store.project))
    let again = try Kernel.bodies(reopened)
    expect(again.count == 2 && close(again[0].volume, 60000) && close(again[1].volume, 1000), "Reabrir: \(again.map(\.volume))")
    if store.project.features.count == 3 {
        let used = store.project.features[2]
        two.removeContour(small)
        let other = try two.addContour(rectangle(300, 0, 5, 5))
        profile.operation = .polygon(two)
        store.apply(profile)
        try await wait()
        expect(store.stops[used.id]?.cause == .lost && store.stops[used.id]?.origin == nil && store.bodies.count == 1,
               "Borrar una región usada no detiene su paso")
        var repaired = used
        repaired.regions = [other]
        store.apply(repaired)
        try await wait()
        expect(store.stops.isEmpty && store.bodies.count == 2, "No se repara al elegir otra región")
        store.moveHistory(back: true)
        try await wait()
        expect(store.stops[used.id] != nil, "Deshacer la reparación no vuelve a detener el paso")
    }

    // F1. A region that was deleted never comes back as another contour.
    var pair = sketch(rectangle(0, 0, 10, 10))
    let second = try pair.addContour(rectangle(20, 0, 30, 10))
    pair.removeContour(PolygonSketch.mainContour)
    var drawn = pair
    try drawn.addContour(rectangle(500, 0, 50, 50))
    let added = try extrusions(drawn, [[PolygonSketch.mainContour]])
    expect(added.bodies.isEmpty, "F1: borrada la región principal, un contorno nuevo la suplanta (\(added.bodies.map(\.volume)))")
    var turned = pair
    try turned.setConstruction(second, true)
    try turned.setConstruction(second, false)
    let back = try extrusions(turned, [[PolygonSketch.mainContour], [second]])
    expect(back.stops[back.steps[0].id] != nil && back.stops[back.steps[1].id] == nil,
           "F1: tras convertir a auxiliar y volver, el paso de la región borrada construye otra y el de esta se detiene")

    // F2. A flat rewrite by the assistant is either refused or gives the outline it sent.
    var lined = sketch(rectangle(0, 0, 40, 40))
    try lined.addLine([20, -5], [20, 45])
    var windowed = sketch(rectangle(0, 0, 40, 40))
    try windowed.addContour(rectangle(10, 10, 10, 10))
    for (name, old, sides) in [("cuadrado con eje", lined, 6), ("placa con ventana", windowed, 8)] {
        let outline = Feature(operation: .polygon(old))
        let base = try Kernel.regenerate(Project(features: [outline])).0
        let points = (0..<sides).map { i -> [Double] in
            let t = Double(i) * 2 * .pi / Double(sides)
            return [30 * cos(t), 30 * sin(t)]
        }
        let fields: [String: Any] = ["type": "create_polygon", "resultRef": outline.id.uuidString, "plane": "XY", "pointsMm": points]
        let item = try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: fields))
        if let next = try? base.applying([item]), case .polygon(let result) = next.features[0].operation {
            expect(result.points.count == sides,
                   "F2: el asistente envía \(sides) puntos sobre \(name) y quedan contornos de \(result.loops.map(\.points.count))")
        }
    }

    // F3. A sweep must not silently leave out contours of its profile.
    var paths = sketch(rectangle(0, 0, 40, 40))
    try paths.addContour(rectangle(100, 0, 40, 40))
    let course = Feature(operation: .polygon(paths))
    let swept = try Kernel.regenerate(Project(features: [course, Feature(operation: .sweep(course.id, 1))]))
    expect(swept.1.isEmpty, "F3: el barrido de un perfil con 2 contornos usa solo el principal sin avisar")

    // Second validation: the new main name survives saving, and a deleted region stays deleted after reopening.
    var renamed = sketch(rectangle(0, 0, 10, 10))
    renamed.removeContour(PolygonSketch.mainContour)
    try renamed.addContour(rectangle(0, 0, 20, 10))
    let saved = try JSONDecoder().decode(PolygonSketch.self, from: JSONEncoder().encode(renamed))
    expect(saved.mainID == renamed.mainID && saved.mainID != PolygonSketch.mainContour, "El nombre del principal no se guarda")
    let kept = try extrusions(saved, [[saved.mainID], [PolygonSketch.mainContour], nil])
    expect(kept.bodies.count == 2 && kept.stops[kept.steps[1].id]?.cause == .lost, "Región nueva o borrada mal resuelta al reabrir")

    // Toggling the main contour to auxiliary and back gives it its name again.
    var toggled = sketch(rectangle(0, 0, 10, 10))
    try toggled.addContour(rectangle(20, 0, 30, 10))
    let before = toggled.regionChoices
    try toggled.setConstruction(before[0], true)
    try toggled.setConstruction(before[0], false)
    expect(toggled.regionChoices == before, "Ida y vuelta del principal: cambia el nombre")

    // Rewrites that must keep working: same points on a sketch with contours, any points on a plain renamed one.
    for (old, points) in [(windowed, rectangle(0, 0, 40, 40) + rectangle(10, 10, 10, 10)),
                          (renamed, rectangle(0, 0, 30, 15))] {
        let outline = Feature(operation: .polygon(old))
        let base = try Kernel.regenerate(Project(features: [outline, Feature(operation: .extrude(outline.id, 10))])).0
        let fields: [String: Any] = ["type": "create_polygon", "resultRef": outline.id.uuidString, "plane": "XY",
                                     "pointsMm": points.map { [$0.x, $0.y] }]
        let item = try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: fields))
        let next = try? base.applying([item])
        if let next, case .polygon(let result) = next.features[0].operation {
            expect(result.mainID == old.mainID && result.regionChoices == old.regionChoices, "La reescritura cambia los nombres")
        } else {
            expect(false, "Se rechaza una reescritura legítima")
        }
    }

    // A sweep still takes a path with a guide line, and a profile whose only contour is not the first one drawn.
    var guided = PolygonSketch(openPath: true, vertices: ([[0, 0], [30, 0], [30, 20]] as [SIMD2<Double>]).map { SketchVertex(position: $0) })
    try guided.addLine([0, 10], [30, 10])
    var only = sketch(rectangle(0, 0, 40, 40))
    try only.addContour(rectangle(100, 0, 40, 40))
    only.removeContour(PolygonSketch.mainContour)
    for (name, profile) in [("trayectoria con guía", guided), ("contorno restante", only)] {
        let route = Feature(operation: .polygon(profile))
        let result = try Kernel.regenerate(Project(features: [route, Feature(operation: .sweep(route.id, 1))]))
        expect(result.1.count == 1, "Barrido de \(name): \(result.2.values.map(\.message))")
    }

    guard failures.isEmpty else { throw CADFailure.message("Regresiones 28.10:\n- " + failures.joined(separator: "\n- ")) }
    print("QA 28.10 regressions passed.")
}
