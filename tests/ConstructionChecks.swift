import Foundation
import OtriformEngine
import simd

// Construction geometry and several contours (README-FASE-28.md, delivery 28-E2).

private func square(_ half: Double) -> [SIMD2<Double>] {
    [[-half,-half],[half,-half],[half,half],[-half,half]]
}

private func throwing(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return true } }

func checkConstruction() throws {
    // Contours: next stays inside, points and bores are the main contour and the normal circles.
    var sketch = PolygonSketch(vertices: square(10).map { SketchVertex(position: $0) })
    let axis = try sketch.addLine([0,-20],[0,20])
    let inner = try sketch.addContour(square(3))
    let circle = try sketch.addCircle([6,6],radius: 1)
    let guide = try sketch.addCircle([0,0],radius: 15,construction: true)
    precondition(sketch.next(3) == 0 && sketch.next(5) == 4 && sketch.next(9) == 6)
    precondition(sketch.hasSide(4) && !sketch.hasSide(5) && sketch.previous(6) == 9)
    precondition(sketch.points.count == 4 && sketch.loops.map(\.id) == [PolygonSketch.mainContour,inner])
    precondition(sketch.bores.count == 1 && sketch.boreIDs == [circle])
    try sketch.validate()

    // Regions: the inner square is a hole of the main one, and so is the circle.
    let parents = [-1,0,0]
    let ids = try sketch.regionIDs(parents: parents)
    precondition(ids == [PolygonSketch.mainContour])
    let region = try sketch.region(PolygonSketch.mainContour,parents: parents)
    precondition(region.loops.count == 2 && region.vertexIDs.count == 8 && region.boreIDs == [circle])
    precondition(throwing { _ = try sketch.region(inner,parents: parents) })
    let round = try sketch.region(circle,parents: [-1,-1,-1])
    precondition(round.loops.isEmpty && round.boreIDs == [circle])
    precondition(throwing { _ = try sketch.region(circle,parents: [-1,2,-1]) }) // A circle cannot have a polygon hole.

    // A constraint between construction and normal geometry is solved with the rest.
    let v = sketch.vertices.map { $0.id! }
    sketch.constraints = [SketchConstraint(kind: .symmetric,refs: [v[0],v[1],axis])]
    try sketch.move(0,to: [-12,-10])
    let ends = sketch.vertices.map(\.position), along = simd_normalize(sketch.vector(4)), middle = (ends[0]+ends[1])/2 - ends[4]
    precondition(abs(along.x*middle.y - along.y*middle.x) < 1e-6 && abs(dot(along,ends[1]-ends[0])) < 1e-6)
    try sketch.validate()
    precondition(sketch.diagnose().freedom != nil)
    let saved = try JSONDecoder().decode(PolygonSketch.self,from: JSONEncoder().encode(sketch))
    precondition(saved == sketch && saved.constructionOpenings == [guide])

    // Appending to the main contour shifts the others and their references.
    var shifted = sketch
    shifted.constraints = nil
    shifted.vertices[7].rule = .parallel
    shifted.vertices[7].reference = 6
    shifted.appendVertex([-14,0])
    precondition(shifted.points.count == 5 && shifted.vertices[8].reference == 7 && shifted.next(4) == 0)
    shifted.removeContour(inner)
    shifted.removeContour(guide)
    precondition(shifted.vertices.count == 7 && shifted.openings.count == 1 && shifted.constructionOpenings == [])

    // Normal to construction and back keeps every name, the closing side included.
    var turned = PolygonSketch(vertices: square(10).map { SketchVertex(position: $0) })
    turned.vertices[3].rule = .vertical
    turned.vertices[1].rule = .parallel
    turned.vertices[1].reference = 3
    let original = turned
    try turned.setConstruction(PolygonSketch.mainContour,true)
    precondition(turned.points.isEmpty && turned.loops.isEmpty && turned.vertices.count == 5 && turned.hasSide(3))
    precondition(turned.constraints?.map(\.kind) == [.coincident])
    precondition(throwing { try turned.validate() }) // Construction alone makes no solid.
    try turned.setConstruction(turned.contourID(0),false)
    precondition(turned.vertices == original.vertices && turned.vertices.map(\.id) == original.vertices.map(\.id))
    precondition(turned.constraints == nil)

    // Circles, points and the main contour drawn after the construction geometry.
    var drawn = PolygonSketch()
    let dot = try drawn.addPoint([1,2])
    for p in square(5) { drawn.appendVertex(p) }
    precondition(drawn.vertices.last?.id == dot && drawn.points.count == 4)
    try drawn.validate()
    precondition(throwing { try drawn.setConstruction(drawn.contourID(4),false) })
    let hole = try drawn.addCircle([0,0],radius: 1)
    try drawn.setConstruction(hole,true)
    precondition(drawn.bores.isEmpty)

    // Trim, extend and remove work inside their own contour.
    var edited = PolygonSketch(vertices: square(20).map { SketchVertex(position: $0) })
    let other = try edited.addContour(square(5))
    try edited.trimCorner(4,distance: 1)
    precondition(edited.vertices.count == 9 && edited.contourRange(4).count == 5 && edited.points.count == 4)
    try edited.extendCorner(4)
    precondition(edited.vertices.count == 8)
    edited.removeVertex(7)
    precondition(edited.loops.last?.id == other && edited.loops.last?.points.count == 3)
    try edited.validate()
    var open = PolygonSketch()
    try open.addContour(square(5),construction: true)
    precondition(throwing { try open.trimCorner(0,distance: 1) })

    // Erasing the main contour point by point and drawing again gives it another name.
    var redrawn = PolygonSketch(vertices: square(5).map { SketchVertex(position: $0) })
    precondition(redrawn.mainID == PolygonSketch.mainContour)
    for i in (0..<4).reversed() { redrawn.removeVertex(i) }
    for p in square(5) { redrawn.appendVertex(p) }
    precondition(redrawn.points.count == 4 && redrawn.loops[0].id != PolygonSketch.mainContour)
    try redrawn.validate()

    // A rewrite keeps the names of construction points and the construction circles.
    var rewritten = PolygonSketch(vertices: sketch.vertices.map { SketchVertex(position: $0.position) })
    rewritten.openings = sketch.openings
    rewritten.keepIDs(of: sketch)
    precondition(rewritten.vertices.map(\.id) == sketch.vertices.map(\.id))
    precondition(rewritten.points.count == 4 && rewritten.boreIDs == [circle])
}
