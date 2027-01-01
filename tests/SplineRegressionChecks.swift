import Foundation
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

    if !failures.isEmpty { throw CADFailure.message("QA 28.20:\n" + failures.joined(separator: "\n")) }
    print("QA 28.20 regressions passed.")
}
