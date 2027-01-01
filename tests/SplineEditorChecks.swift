import Foundation
import simd

// Sketch editor with splines (task 28.18).

private typealias P = SIMD2<Double>

func checkSplineEditor() throws {
    // A path drawn by clicks: starts empty, then continues with a straight joint.
    var path = PolygonSketch(openPath: true)
    try path.drawSpline([[0,0],[5,4],[10,0]], closed: false, interpolated: true)
    precondition(path.vertices.count == 2 && path.vertices[0].spline?.points == [[5,4]])
    try path.drawSpline([[20,0],[25,5],[30,0]], closed: false, interpolated: false)
    precondition(path.vertices.count == 4 && path.vertices[1].spline == nil && path.vertices[2].spline != nil)
    try path.validate()
    let before = path
    do { try path.drawSpline([[30,0],[31,1],[32,0]], closed: true, interpolated: true); fatalError("cerrada") }
    catch { precondition(path == before) }

    // Both corners next to a curve are offered, and accepting them clears the list.
    precondition(path.sharpCurveCorners.map(\.to) == [1, 2])
    try path.smoothCorner(0, 1)
    try path.solveRelations()
    precondition(path.sharpCurveCorners.allSatisfy { $0.to != 1 })

    // Clicks select by the curve, not the chord.
    var loop = PolygonSketch()
    let id = try loop.drawSpline([[0,0],[10,0],[10,10],[0,10]], closed: true, interpolated: true)
    let top = loop.evaluate(side: 0, at: 0.5).position
    precondition(loop.pick(near: top, tolerance: 0.5) == SketchPick(element: .segment, id: id))
    precondition(loop.spline(near: top, tolerance: 0.5) == 0 && loop.spline(near: [5,5], tolerance: 0.5) == nil)
    precondition(loop.name(SketchPick(element: .segment, id: id)).hasPrefix("Spline "))

    // A point in each stretch, and the tangent handle.
    for gap in 0...3 {
        var s = loop
        try s.insertSplinePoint(0, gap: gap)
        precondition(s.vertices[0].spline!.points.count == 4 && s.vertices[0].spline!.points[gap] != loop.vertices[0].spline!.points.first)
        try s.validate()
    }
    var control = PolygonSketch()
    try control.drawSpline([[0,0],[10,0],[10,10],[0,10]], closed: true, interpolated: false)
    try control.setHandle(0, atEnd: false, degrees: 90, distance: 4)
    precondition(length(control.evaluate(side: 0, at: 0).tangent - P(0,1)) < 1e-9)
    try control.setHandle(0, atEnd: true, degrees: 180, distance: 4)
    precondition(length(control.evaluate(side: 0, at: 1).tangent - P(1,0)) < 1e-9)

    // The comb is no longer than asked, and straight things have none.
    let teeth = loop.combs(size: 3).flatMap { $0 }
    precondition(!teeth.isEmpty && teeth.allSatisfy { length($0.tip - $0.on) <= 3 + 1e-9 } && loop.minimumRadius(side: 0)! > 0)
    precondition(PolygonSketch.regular(4).combs(size: 3).isEmpty)
    print("Spline editor checks passed.")
}
