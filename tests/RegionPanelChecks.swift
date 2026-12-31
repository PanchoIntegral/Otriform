import Foundation
import simd

func checkRegionPanel() throws {
    var sketch = PolygonSketch(vertices: ([[0, 0], [20, 0], [20, 20], [0, 20]] as [SIMD2<Double>]).map { SketchVertex(position: $0) })
    let second = try sketch.addContour([[40, 0], [60, 0], [50, 15]])
    let axis = try sketch.addLine([-5, -5], [-5, 30])
    try sketch.addPoint([80, 0])
    let auxiliary = try sketch.addCircle([0, 40], radius: 3, construction: true)
    let choices = sketch.regionChoices
    precondition(choices == [PolygonSketch.mainContour, second])
    precondition(sketch.regionName(second) == "Contorno 2 · P5–P7")

    // Construction geometry is listed as such, and its open sides are the only ones offered.
    precondition(sketch.contours.map(sketch.contourName) == ["Contorno principal · P1–P4", "Contorno 2 · P5–P7",
                                                             "Línea auxiliar · P8–P9", "Punto auxiliar · P10"])
    precondition(sketch.sides == [0, 1, 2, 3, 4, 5, 6, 7])
    precondition(sketch.name(SketchPick(element: .segment, id: axis)) == "P8 → P9 (auxiliar)")
    precondition(sketch.name(SketchPick(element: .point, id: auxiliary)) == "Centro del círculo auxiliar 1")
    precondition(sketch.pick(near: [50, 0.2], tolerance: 1)?.id == sketch.vertices[4].id)
    precondition(sketch.pick(near: [-5, 10], tolerance: 1)?.id == axis)

    // No choice, a choice and a choice that is gone.
    precondition(needsRegion(nil, among: choices) && needsRegion([UUID()], among: choices) && needsRegion([], among: choices))
    precondition(!needsRegion([second], among: choices) && !needsRegion(nil, among: [second]) && !needsRegion(nil, among: []))

    // Several regions become one step each, always with the same names.
    var feature = Feature(operation: .extrude(UUID(), 10))
    precondition(feature.perRegion.map(\.id) == [feature.id])
    feature.regions = choices
    let steps = feature.perRegion
    precondition(steps.map(\.regions) == choices.map { [$0] } && steps[0].id == feature.id && steps[1].id != feature.id)
    precondition(steps.map(\.id) == feature.perRegion.map(\.id))
    print("Region panel passed.")
}
