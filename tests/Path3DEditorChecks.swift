import Foundation
import simd

// Editor of three-dimensional paths (task 28.23): camera, snapping, edits and the sweep preview.

private typealias P = SIMD3<Double>

func checkPath3DEditor() throws {
    // What a click gives back lies on the working plane through the anchor, and shows where it was clicked.
    let size = CGSize(width: 600, height: 400)
    let camera = View3D(scale: 3, center: [10, 20, 5], size: size)
    let click = CGPoint(x: 150, y: 120)
    for (plane, normal) in [(Plane.xy, 2), (.xz, 1), (.yz, 0)] {
        let p = camera.position(at: click, plane: plane, through: [1, 2, 3], step: 0)!
        precondition(abs(p[normal] - P(1, 2, 3)[normal]) < 1e-9)
        let back = camera.point(p)
        precondition(hypot(back.x - click.x, back.y - click.y) < 1e-6)
    }
    let top = View3D(azimuth: -.pi / 2, elevation: .pi / 2, size: size)
    precondition(top.position(at: click, plane: .xz, through: .zero, step: 0) == nil, "Plano de canto")
    // Along an axis: 30 points to the right are 10 mm of X at 3 points per mm. Z points at this camera.
    var flat = top
    flat.scale = 3
    precondition(abs(flat.travel(CGSize(width: 30, height: 0), axis: 0)! - 10) < 1e-9)
    precondition(flat.travel(CGSize(width: 30, height: 0), axis: 2) == nil)

    var path = try Path3D(points: [Path3DPoint(position: .zero), Path3DPoint(position: [50, 0, 0]),
                                   Path3DPoint(position: [80, 30, 0])])
    precondition(path.snap(flat.point([50, 0, 0]), view: flat) == P(50, 0, 0))
    precondition(path.snap(flat.point([50, 0, 0]), view: flat, excluding: Path3DPick(point: 1)) == nil)
    precondition(path.sharpJoints.isEmpty)

    // A spline makes its joints sharp until they are marked.
    try path.insertControl([65, 10, 5], side: 1, at: 0)
    try path.splitSpline(1, gap: 1)
    precondition(path.points[1].spline!.points == [[65, 10, 5], [72.5, 20, 2.5]] && path.picks.count == 5)
    precondition(path.sharpJoints == [1])
    try path.move(Path3DPick(point: 1, control: 0), to: [66, 11, 6])
    precondition(path.position(Path3DPick(point: 1, control: 0)) == P(66, 11, 6))
    try path.setTangent(1, true)
    precondition(path.sharpJoints.isEmpty)
    do { try path.splitSpline(0, gap: 0); fatalError("recta") } catch {}

    let straight = try Path3D(points: [Path3DPoint(position: .zero), Path3DPoint(position: [100, 0, 0])])
    let mesh = try Kernel.queue.sync { try sweepTriangles(straight, radius: 5) }
    precondition(!mesh.isEmpty && mesh.count % 3 == 0 && mesh.allSatisfy { $0.x > -0.01 && $0.x < 100.01 && abs($0.y) <= 5.01 })
    _ = try Kernel.queue.sync { try sweepTriangles(path, radius: 2) }
    do { _ = try Kernel.queue.sync { try sweepTriangles(straight, radius: 0) }; fatalError("radio cero") }
    catch { precondition(!error.localizedDescription.isEmpty) }
    print("Path3D editor checks passed.")
}
