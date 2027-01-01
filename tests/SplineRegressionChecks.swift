import Foundation
import OtriformEngine
import simd

// QA of delivery 28-E4 (task 28.20). Lists every failure before throwing.

/// A 300 x 100 rectangle whose lower side is a wavy spline with `count` points.
private func wavy(_ count: Int) throws -> PolygonSketch {
    var sketch = PolygonSketch(vertices: [[0, 0], [300, 0], [300, 100], [0, 100]].map { SketchVertex(position: $0) })
    try sketch.makeSpline(0, points: (1...count).map { SIMD2(Double($0) * 300 / Double(count+1), $0 % 2 == 0 ? -3 : -1) })
    return sketch
}

func checkSplineRegressions() throws {
    var failures: [String] = []

    // F1: whatever the editor accepts, the engine builds. 127 and 128 points make more than 128 poles.
    for count in [126, 127, 128] {
        guard let sketch = try? wavy(count) else { continue } // Refusing it while editing is a fix too.
        do { _ = try sketch.nesting() }
        catch { failures.append("F1: el boceto acepta \(count) puntos de spline y el motor lo rechaza: \(error.localizedDescription)") }
    }

    // F2: the region list is made in the body of the views, and a 64 point spline must not stall them.
    // Generous limits: a 128 vertex profile without splines extrudes in 68 ms.
    let heavy = try wavy(64)
    var start = Date()
    _ = heavy.regionChoices
    var took = -start.timeIntervalSinceNow
    if took > 0.2 { failures.append("F2: listar la región de una spline de 64 puntos tarda \(took) s (límite 0,2 s, hilo principal)") }
    let drawn = Feature(operation: .polygon(heavy))
    start = Date()
    _ = try Kernel.regenerate(Project(features: [drawn, Feature(operation: .extrude(drawn.id, 5))]))
    took = -start.timeIntervalSinceNow
    if took > 1 { failures.append("F2: extruir una spline de 64 puntos tarda \(took) s (límite 1 s)") }

    // F3: deleting a point leaves a sketch that can be used, or nothing changes.
    var half = PolygonSketch(vertices: [[0, 0], [20, 0]].map { SketchVertex(position: $0) })
    half.vertices[0].spline = SketchSpline(interpolated: true, points: [[10, -8]])
    try half.validate()
    half.removeVertex(1)
    do { if !half.vertices.isEmpty { try half.validate() } }
    catch { failures.append("F3: eliminar un punto deja un boceto inválido: \(error.localizedDescription)") }

    // F4: the mesh of a sweep along a spline is the body: closed and with its volume.
    var course = PolygonSketch(openPath: true, vertices: [[0, 0], [200, 0]].map { SketchVertex(position: $0) })
    try course.makeSpline(0, points: (1...9).map { SIMD2(Double($0) * 20, $0 % 2 == 0 ? 8 : -8) })
    let path = Feature(operation: .polygon(course))
    let tube = try Kernel.regenerate(Project(features: [path, Feature(operation: .sweep(path.id, 3))])).bodies[0]
    let meshed = stride(from: 0, to: tube.vertices.count, by: 3).reduce(0.0) { sum, i in
        let p = tube.vertices[i..<(i+3)].map { SIMD3(Double($0.x), Double($0.y), Double($0.z)) }
        return sum + dot(p[0], cross(p[1], p[2])) / 6
    }
    if !tube.isClosedMesh() || abs(meshed - tube.volume) > 0.02 * tube.volume {
        failures.append("F4: barrido con spline: malla cerrada \(tube.isClosedMesh()), volumen de la malla \(meshed) y del cuerpo \(tube.volume)")
    }

    // F5: a spline body exported to STEP and imported again measures the same.
    let dense = try wavy(64)
    let file = URL.temporaryDirectory.appending(path: "otriform-qa-\(UUID()).step")
    defer { try? FileManager.default.removeItem(at: file) }
    var error = FXError()
    let written = PolygonSketch.withEngineLoops(dense.loops.map(\.points), dense.loops.map(\.splines)) { spans -> Double in
        let shape = fx_extrude_region(0, spans, spans.count, [], 0, 5, &error)
        defer { fx_free_shape(shape) }
        var size = FXMeasure()
        guard fx_measure(shape, &size, &error) != 0, fx_export(shape, file.path, 0, 0.05, &error) != 0 else { return 0 }
        return size.volume
    }
    let back = Feature(operation: .imported(try Kernel.importSTEP(Data(contentsOf: file))))
    let imported = try Kernel.regenerate(Project(features: [back])).bodies[0].volume
    if written <= 0 || abs(imported - written) > 1e-4 * written {
        failures.append("F5: el STEP de un sólido con splines mide \(written) mm³ y reimportado \(imported)")
    }

    // F6: hollowing a spline body succeeds or is refused, it does not end the process. Last, because today it does.
    FileHandle.standardError.write(Data((failures.joined(separator: "\n") + "\nQA 28.20 F6: vaciando una extrusión de spline cerrada...\n").utf8))
    var blob = PolygonSketch()
    try blob.addSpline([[92.2776821857669, 0], [87.21177660190035, 9.904276704593233], [83.52884334108681, 19.743043769533948],
                        [75.7719659467949, 27.317846355094918], [65.39132448847228, 30.575720555132605], [55.20033555003439, 27.22024973535542],
                        [45.46667162911459, 25.172463141455754], [37.36902852905542, 18.989639814453152], [29.53964007179394, 11.086664338902008],
                        [27.238025951347716, 4.012184665243067e-15], [34.195958373062396, -9.391903075971314], [37.44591710952507, -18.925122634939317],
                        [43.794464528649264, -28.068810800239095], [54.87908250777719, -29.042166273405535], [65.70031655057505, -32.32810161934234],
                        [73.66272079997236, -23.664526595180213], [82.44441337466813, -18.833098984674447], [86.9649830579481, -9.814451200585573]], closed: true)
    let cup = Feature(operation: .polygon(blob)), block = Feature(operation: .extrude(cup.id, 8))
    let solid = try Kernel.regenerate(Project(features: [cup, block])).project
    let hollow = Feature(operation: .detail(block.id, Detail(kind: .shell, face: 3, edge: 0), 0.5))
    _ = try Kernel.regenerate(Project(features: solid.features + [hollow]))

    // F7: the STEP of a filleted or chamfered spline body can be read back with the same volume.
    for (kind, title) in [(DetailKind.fillet, "redondeo"), (.chamfer, "chaflán")] {
        let detail = Feature(operation: .detail(block.id, Detail(kind: kind, face: 3, edge: 0), 0.5))
        let made = try Kernel.regenerate(Project(features: solid.features + [detail]))
        let volume = made.bodies[0].volume
        do {
            let step = try Kernel.export(made.project, body: detail.id, stl: false, deflection: 0.05)
            let read = Feature(operation: .imported(try Kernel.importSTEP(step)))
            let again = try Kernel.regenerate(Project(features: [read])).bodies[0].volume
            if abs(again - volume) > 1e-3 * volume {
                failures.append("F7: STEP de un \(title) sobre spline mide \(again) mm³ y el original \(volume)")
            }
        } catch { failures.append("F7: STEP de un \(title) sobre spline no se puede importar: \(error.localizedDescription)") }
    }

    // F8: a STEP that the export accepts is also read back by the app as the same body, not as one of its pieces.
    var star = PolygonSketch()
    try star.addSpline([[89.88, 0], [89.42, 12.19], [80.87, 20.87], [71.81, 28.51], [60, 28.09], [49.8, 24.61], [35.94, 24.06],
                        [28.62, 13], [33.14, 0], [35.18, -10.28], [41.07, -18.93], [46.85, -31.74], [60, -29.33], [70.33, -24.93],
                        [84.63, -24.63], [89.66, -12.29]], closed: true)
    let outline = Feature(operation: .polygon(star)), slab = Feature(operation: .extrude(outline.id, 8))
    let soft = Feature(operation: .detail(slab.id, Detail(kind: .fillet, face: 3, edge: 0), 0.5))
    let full = try Kernel.regenerate(Project(features: [outline, slab, soft]))
    // Rejecting the export is also correct: only a file that reads as another body fails.
    if let step = try? Kernel.export(full.project, body: soft.id, stl: false, deflection: 0.05) {
        let read = Feature(operation: .imported(try Kernel.importSTEP(step)))
        let again = try Kernel.regenerate(Project(features: [read])).bodies[0].volume
        if abs(again - full.bodies[0].volume) > 1e-3 * full.bodies[0].volume {
            failures.append("F8: el STEP exportado sin aviso se importa con \(again) mm³ y el original mide \(full.bodies[0].volume)")
        }
    }

    if !failures.isEmpty { throw CADFailure.message("QA 28.20:\n" + failures.joined(separator: "\n")) }
    print("QA 28.20 regressions passed.")
}
