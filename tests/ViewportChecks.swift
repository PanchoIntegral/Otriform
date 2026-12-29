import AppKit
import OtriformEngine
import simd

/// Hidden bodies and the section, by the pixels drawn and by what a click reaches.
@MainActor
func checkViewport() async throws {
    // A 40 mm block with a closed 20 mm cavity, and a small block behind it.
    let outer = Feature(operation: .box(40,40,40)), core = Feature(operation: .box(20,20,20))
    let inner = Feature(operation: .transform(core.id,Placement(x: 10,y: 10,z: 10)))
    let hollow = Feature(operation: .cut(outer.id,inner.id),finish: .copper)
    let box = Feature(operation: .box(10,10,10)), behind = Feature(operation: .transform(box.id,Placement(x: 15,y: 60,z: 15)))
    let bodies = try Kernel.bodies(Project(features: [outer,core,inner,hollow,box,behind]))
    precondition(bodies.map(\.id) == [hollow.id,behind.id])

    let view = MetalViewport()
    view.frame = CGRect(x: 0,y: 0,width: 640,height: 480)
    let window = NSWindow(contentRect: view.bounds,styleMask: .borderless,backing: .buffered,defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderBehindDesktop()
    defer { window.close() }
    view.framebufferOnly = false
    view.showGrid = false
    view.showEdges = false
    view.load(bodies)
    view.orient("Frontal")

    func place(_ p: SIMD3<Float>) -> SIMD2<Float> {
        let o = view.overlay, q = p-o.center
        return (SIMD2(dot(q,o.right),dot(q,o.up))*o.scale + o.pan + 1)/2
    }
    var picked: (UUID?,UInt32?,UInt32?)?
    view.pick = { id,face,edge,_ in picked = (id,face,edge) }
    func click(_ p: SIMD3<Float>, _ flags: NSEvent.ModifierFlags = []) -> (UUID?,UInt32?,UInt32?)? {
        view.redraw()
        let at = place(p), point = view.convert(CGPoint(x: CGFloat(at.x)*640,y: CGFloat(at.y)*480),to: nil)
        picked = nil
        for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event = NSEvent.mouseEvent(with: kind,location: point,modifierFlags: flags,timestamp: 0,
                windowNumber: window.windowNumber,context: nil,eventNumber: 1,clickCount: 1,pressure: 1)!
            kind == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
        }
        return picked
    }
    /// Mean colour around each point, once the GPU has finished: two equal reads of a painted frame.
    func colors(_ points: [SIMD3<Float>]) async throws -> [SIMD3<Float>] {
        view.redraw()
        guard let texture = view.currentDrawable?.texture else { fatalError("Missing drawable") }
        view.draw(in: view)
        var last: [SIMD3<Float>] = []
        for _ in 0..<200 {
            try await Task.sleep(for: .milliseconds(20))
            let now = points.map { point -> SIMD3<Float> in
                let at = place(point), side = 12
                var pixels = [SIMD4<UInt8>](repeating: .zero,count: side*side)
                let region = MTLRegionMake2D(Int(at.x*Float(texture.width))-side/2,Int((1-at.y)*Float(texture.height))-side/2,side,side)
                texture.getBytes(&pixels,bytesPerRow: side*4,from: region,mipmapLevel: 0)
                return pixels.reduce(.zero) { $0 + SIMD3(Float($1.z),Float($1.y),Float($1.x)) } / Float(pixels.count)
            }
            if now == last, now.allSatisfy({ $0 != .zero }) { return now }
            last = now
        }
        fatalError("The frame never finished")
    }
    let background = SIMD3<Float>(0.075,0.091,0.12)*255
    func same(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool { distance(a,b) < 4 }

    // Hiding: the click and the pixels reach the body behind, and the camera stays.
    let middle = SIMD3<Float>(20,20,20), wall = SIMD3<Float>(5,20,20)
    let whole = try await colors([middle,wall])
    precondition(same(whole[0],whole[1]) && click(middle)?.0 == hollow.id)
    let center = view.overlay.center, scale = view.overlay.scale
    view.hiddenBodies = [hollow.id]
    view.selected = [hollow.id]
    precondition(click(middle)?.0 == behind.id && click(wall)! == (nil,nil,nil))
    precondition(view.overlay.center == center && view.overlay.scale == scale && view.overlay.body == nil && view.overlay.handles.isEmpty)
    view.selected = []
    let uncovered = try await colors([middle,wall])
    precondition(!same(uncovered[0],whole[0]) && same(uncovered[1],background))
    view.orient("Ajustar")
    view.redraw()
    precondition(view.overlay.center == (bodies[1].minimum+bodies[1].maximum)/2 && view.overlay.scale.x > scale.x)
    // Shown again, the large body is drawn in full although the frame is still the small one.
    view.hiddenBodies = []
    precondition(click(middle)?.0 == hollow.id)
    let again = try await colors([middle])
    precondition(same(again[0],whole[0]),"\(again) \(whole)")
    view.hiddenBodies = Set(bodies.map(\.id))
    view.orient("Ajustar")
    precondition(click(middle)! == (nil,nil,nil))
    let empty = try await colors([middle])
    precondition(same(empty[0],background))
    view.hiddenBodies = []
    view.orient("Ajustar")
    view.redraw()

    // Section of the hollow block on each axis, seen from the removed side: the cap fills the wall and not the cavity.
    for (axis,preset,flipped) in [(0,"Lateral",false),(1,"Frontal",true),(2,"Superior",false)] {
        view.orient(preset)
        view.section = nil
        var at = middle, inWall = middle
        inWall[(axis+1)%3] = 5
        let solid = click(at)!
        precondition(solid.1 != nil)
        view.section = SectionCut(axis: axis,position: 20,flipped: flipped)
        let cut = try await colors([inWall,at])
        precondition(!same(cut[0],cut[1]) && !same(cut[1],background),"\(preset): \(cut)")
        let cap = click(inWall)!, cavity = click(at)!
        precondition(cap == (hollow.id,nil,nil),"\(preset): \(cap)")
        precondition(cavity.0 == hollow.id && cavity.1 != nil && cavity.1 != solid.1,"\(preset): \(cavity)")
        // A click exactly on the cap does not offer an edge either.
        at[(axis+1)%3] = 0.1
        precondition(click(at,.option)?.2 == nil)
        // From the kept side the cut is behind the block.
        view.section?.flipped.toggle()
        precondition(click(inWall)?.1 == solid.1)
        // Material removed in front of everything: background or the body behind.
        view.section = SectionCut(axis: axis,position: flipped ? 200 : -200,flipped: flipped)
        precondition(click(inWall)! == (nil,nil,nil))
    }
    view.orient("Frontal")
    view.section = SectionCut(axis: 1,position: 50,flipped: true)
    precondition(click(middle)?.0 == behind.id && click(wall)! == (nil,nil,nil))
    // A face lying on the cut leaves neither a flake of the removed body nor a hole in the kept one.
    view.section = SectionCut(axis: 1,position: 40,flipped: true)
    precondition(click(wall)! == (nil,nil,nil))
    let flake = try await colors([wall])
    precondition(same(flake[0],background))
    view.section = SectionCut(axis: 1,position: 0,flipped: true)
    precondition(click(wall)! == (hollow.id,nil,nil))
    // Hidden bodies have no cap.
    view.section = SectionCut(axis: 1,position: 20,flipped: true)
    view.hiddenBodies = [hollow.id]
    precondition(click(wall)! == (nil,nil,nil))
    let bare = try await colors([wall])
    precondition(same(bare[0],background))
    view.hiddenBodies = []
    // The cut follows a displaced body.
    view.offsets = [hollow.id: [0,30,0]]
    view.redraw()
    precondition(click(wall)?.1 != nil)
    view.offsets = [:]

    // An open sheet is cut without a cap, seen along its normal and edge-on.
    let net = bodies[0], half = net.vertices.filter { $0.face == net.vertices[0].face }
    let sheet = Body(id: UUID(),vertices: half,outlines: [],finish: .jade,material: nil,minimum: net.minimum,maximum: net.maximum,
                     dimensions: net.dimensions,volume: 0,centroid: net.centroid)
    view.load([sheet])
    for axis in 0..<3 {
        view.section = SectionCut(axis: axis,position: 20)
        for (preset,point) in [("Lateral",SIMD3<Float>(20,5,5)),("Superior",SIMD3<Float>(5,5,20)),("Frontal",SIMD3<Float>(5,20,5))] {
            view.orient(preset)
            let hit = click(point)!, pixel = try await colors([point])
            precondition((hit.0 == nil) == same(pixel[0],background) && (hit.0 == nil || hit.1 != nil),"\(axis) \(preset)")
        }
    }

    // A plane that misses the visible bodies returns to their middle; an existing position stays.
    precondition(SectionCut(axis: 1).placed(bodies)?.position == 35)
    precondition(SectionCut(axis: 1,position: 65).placed(bodies)?.position == 65)
    precondition(SectionCut(axis: 1,position: 65).placed([bodies[0]])?.position == 20)
    precondition(SectionCut().placed([]) == nil)
    print("Hidden bodies and section: drawing, caps, picking, framing and open sheets passed.")
}
