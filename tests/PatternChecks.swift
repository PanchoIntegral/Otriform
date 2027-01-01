import AppKit
import simd
import SwiftUI

/// Phase 29, fourth delivery: what a hole, a relief or a rib did, again in other places.
@MainActor
func checkPatterns() async throws {
    func expect(_ condition: Bool, _ message: String) { precondition(condition, "Patrones: \(message)") }
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 0.05 }
    func open(_ project: Project) throws -> (project: Project, bodies: [Body], stops: [UUID: StepStop]) { try Kernel.regenerate(project) }
    func volume(_ project: Project) throws -> Double { try open(project).bodies.last!.volume }
    let pi = Double.pi

    let plate = Feature(operation: .box(100, 60, 10))
    let flat = try Kernel.bodies(Project(features: [plate]))[0]
    let low = SIMD3<Double>(flat.minimum)
    func hole(_ x: Double, _ y: Double, _ d: Double) -> Feature {
        Feature(operation: .hole(plate.id, .xy, low.x + x, low.y + y, d))
    }
    func repeated(_ seed: Feature, _ edit: (inout Distribution) -> Void) -> Feature {
        var pattern = Distribution()
        edit(&pattern)
        return Feature(operation: .featurePattern(seed: seed.id, distribution: pattern))
    }

    // Four holes in a line, and the original's diameter drives them all.
    let drill = hole(20, 30, 6)
    let line = repeated(drill) { ($0.count, $0.spacing) = (4, 20) }
    let four = try open(Project(features: [plate, drill, line]))
    expect(near(four.bodies.last!.volume, 60000 - 360 * pi) && four.bodies.count == 1 && four.project.schemaVersion == Project.currentVersion,
           "four holes \(four.bodies.last!.volume)")
    var wider = four.project
    wider.features[1].operation = hole(20, 30, 8).operation
    let wide = try Kernel.regenerate(wider, from: four.project).bodies.last!.volume
    expect(near(wide, 60000 - 640 * pi), "a wider original \(wide)")
    var thicker = four.project
    thicker.features[0].operation = .box(100, 60, 20)
    let deep = try Kernel.regenerate(thicker, from: four.project).bodies.last!.volume
    expect(near(deep, 120000 - 720 * pi), "a thicker plate \(deep)")

    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data = try encoder.encode(four.project)
    let read = try JSONDecoder().decode(Project.self, from: data)
    let again = try encoder.encode(read)
    let reopened = try volume(read)
    expect(again == data && near(reopened, 60000 - 360 * pi), "reopened")

    // Six in a full turn, a mirror pair, and four along a closed outline by length.
    let off = hole(70, 30, 6)
    let turned = try volume(Project(features: [plate, off, repeated(off) {
        ($0.kind, $0.count, $0.axis, $0.center) = (.circular, 6, .z, [low.x + 50, low.y + 30, 0])
    }]))
    expect(near(turned, 60000 - 540 * pi), "circle \(turned)")
    let pair = try open(Project(features: [plate, drill, repeated(drill) { ($0.kind, $0.offset) = (.mirror, low.x + 50) }])).bodies.last!
    expect(near(pair.volume, 60000 - 180 * pi) && near(pair.centroid.x, low.x + 50), "mirror \(pair.volume) \(pair.centroid.x)")
    let outline = Feature(operation: .polygon(PolygonSketch(vertices: [[0, 0], [40, 0], [40, 20], [0, 20]].map { SketchVertex(position: $0) })))
    let corner = hole(20, 20, 6)
    let along = repeated(corner) { ($0.kind, $0.count, $0.path) = (.curve, 4, outline.id) }
    let curved = try open(Project(features: [plate, outline, corner, along])).bodies.last!
    // Places at 0, 30, 60 and 90 of 120 mm: offsets (0,0), (30,0), (40,20) and (10,20).
    expect(near(curved.volume, 60000 - 360 * pi) && along.operation.inputs == [corner.id, outline.id], "curve \(curved.volume)")
    expect(near(curved.centroid.x, (low.x + 50) - (360 * pi * (20 + 20 - 50) / curved.volume)), "places along the curve \(curved.centroid)")

    // 2 and 128 instances.
    let tiny = hole(5, 30, 0.5)
    for count in [2, 32, 128] {
        let started = Date()
        let made = try volume(Project(features: [plate, tiny, repeated(tiny) { ($0.count, $0.spacing) = (count, 0.7) }]))
        print("Pattern of \(count): \(String(format: "%.2f", -started.timeIntervalSinceNow)) s")
        expect(near(made, 60000 - Double(count) * pi * 0.625), "\(count) instances \(made)")
    }

    // A copy that leaves the part drops the whole pattern, and says which one.
    let outside = try open(Project(features: [plate, drill, repeated(drill) { ($0.count, $0.spacing) = (4, 30) }]))
    expect(outside.stops.values.first?.message.hasPrefix("Instancia 4") == true && near(outside.bodies.last!.volume, 60000 - 90 * pi),
           "off the edge \(outside.stops)")

    // A face of an instance that is no longer there stops what used it instead of moving to another one.
    let top = four.bodies.last!
    let rim = SIMD3<Float>(Float(low.x + 80), Float(low.y + 33), Float(low.z + 10))
    let edge = top.nearestEdge(to: rim, within: 0.5)!
    let rounded = Feature(operation: .detail(line.id, Detail(kind: .chamfer, face: 0, edge: edge), 0.5))
    let full = try open(Project(features: [plate, drill, line, rounded])).project
    var fewer = full
    var three = Distribution()
    (three.count, three.spacing) = (3, 20)
    fewer.features[2].operation = .featurePattern(seed: drill.id, distribution: three)
    let lost = try Kernel.regenerate(fewer, from: full)
    expect(lost.stops[rounded.id]?.cause == .lost, "a removed instance \(lost.stops)")

    // A copy made afterwards follows the original and its pattern; copies already made are not changed from one of them.
    let copy = Feature(operation: .transform(line.id, Placement(x: 0, y: 100, copy: true)))
    let both = try open(Project(features: [plate, drill, line, copy]))
    var grown = both.project
    grown.features[1].operation = hole(20, 30, 8).operation
    let pieces = try Kernel.regenerate(grown, from: both.project).bodies
    expect(pieces.count == 2 && pieces.allSatisfy { near($0.volume, 60000 - 640 * pi) }, "copies follow \(pieces.map(\.volume))")
    let twin = Feature(operation: .transform(plate.id, Placement(x: 0, y: 100, copy: true)))
    _ = try Project(features: [plate, twin, drill]).updatingCopies(of: drill.id) { _ in .zero }
    do {
        _ = try Project(features: [plate, twin, drill, line]).updatingCopies(of: drill.id) { _ in .zero }
        expect(false, "a pattern moved to copies")
    } catch { expect(error.localizedDescription.hasPrefix("Un patrón"), "copies \(error.localizedDescription)") }

    // Suppressing the curve suppresses the pattern that follows it.
    var unpathed = Project(features: [plate, outline, corner, along])
    unpathed.features[1].suppressed = true
    expect(near(try! volume(unpathed), 60000 - 90 * pi), "suppressed curve")

    // Suppressing the original suppresses the pattern; formulas drive the spacing.
    var off2 = four.project
    off2.features[1].suppressed = true
    expect(near(try! volume(off2), 60000), "suppressed")
    var driven = four.project
    driven.variables = "p = 10 mm"
    driven.features[2].formulas = ["distance": "p"]
    let close = try open(driven).project
    guard case .featurePattern(_, let used) = close.features[2].operation else { fatalError() }
    expect(used.spacing == 10, "formula")

    // Bosses and pockets drawn on a face.
    for cut in [false, true] {
        var square = PolygonSketch(vertices: [[-40, -5], [-35, -5], [-35, 0], [-40, 0]].map { SketchVertex(position: $0) })
        let up = flat.faceNumbers.first { flat.face($0)!.normal.z > 0.9 }!
        square.support = SketchSupport(body: plate.id, face: up)
        let sketch = Feature(operation: .polygon(square))
        let boss = Feature(operation: .relief(sketch.id, 2, cut))
        let made = try volume(Project(features: [plate, sketch, boss, repeated(boss) { ($0.count, $0.spacing) = (4, 20) }]))
        expect(near(made, cut ? 59800 : 60200), "relief \(cut) \(made)")
    }

    // Ribs: three walls on a base.
    let base = Feature(operation: .box(60, 40, 5))
    let slab = try Kernel.bodies(Project(features: [base]))[0]
    let upper = slab.faceNumbers.first { slab.face($0)!.normal.z > 0.9 }!
    let trace = Feature(operation: .polygon(PolygonSketch(openPath: true, vertices: [[-20, -10], [20, -10]].map { SketchVertex(position: $0) })))
    var wall = Detail(kind: .rib, face: upper, edge: 0)
    (wall.path, wall.second) = (trace.id, 10)
    let rib = Feature(operation: .detail(base.id, wall, 2))
    let walls = try volume(Project(features: [base, trace, rib, repeated(rib) { ($0.count, $0.axis, $0.spacing) = (3, .y, 10) }]))
    expect(near(walls, 14400), "ribs \(walls)")

    // Walls down to the floor of a tray, each trimmed on its own. Their faces keep names, so later steps can use them.
    let block = Feature(operation: .box(60, 40, 10))
    let blank = try Kernel.bodies(Project(features: [block]))[0]
    let lid = blank.faceNumbers.first { blank.face($0)!.normal.z > 0.9 }!
    let tray = Feature(operation: .detail(block.id, Detail(kind: .shell, face: lid, edge: 0), 2))
    let hollow = try Kernel.bodies(Project(features: [block, tray]))[0]
    let lip = hollow.faceNumbers.first { abs(hollow.face($0)!.centre.z - hollow.maximum.z) < 0.01 }!
    let span = Feature(operation: .polygon(PolygonSketch(openPath: true, vertices: [[-29, -8], [29, -8]].map { SketchVertex(position: $0) })))
    var divider = Detail(kind: .rib, face: lip, edge: 0)
    (divider.path, divider.reversed) = (span.id, true)
    let first = Feature(operation: .detail(tray.id, divider, 2))
    let thrice = repeated(first) { ($0.count, $0.axis, $0.spacing) = (3, .y, 8) }
    let divided = try open(Project(features: [block, tray, span, first, thrice]))
    let one = try volume(Project(features: [block, tray, span, first]))
    expect(near(divided.bodies.last!.volume, one + 2 * (one - hollow.volume)), "dividers \(divided.bodies.last!.volume) \(divided.stops)")
    let last = divided.bodies.last!
    let crest = last.nearestEdge(to: SIMD3(last.minimum.x + 30, (last.minimum.y + last.maximum.y) / 2 + 9, last.maximum.z), within: 0.6)!
    let after = try open(Project(features: [block, tray, span, first, thrice,
                                            Feature(operation: .detail(thrice.id, Detail(kind: .chamfer, face: 0, edge: crest), 0.3))]))
    guard case .detail(_, let kept, _) = after.project.features.last!.operation else { fatalError() }
    expect(kept.edgeReference != nil && after.stops.isEmpty, "the faces of a copy have names")

    // The window: preview, apply, one undo and STEP.
    let store = Workspace()
    func wait() async throws { while store.busy { try await Task.sleep(for: .milliseconds(10)) } }
    for step in [plate, drill] {
        store.apply(step)
        try await wait()
    }
    store.previewFeature(line)
    try await wait()
    let previewed = store.featurePreview?.last?.volume ?? 0
    expect(near(previewed, 60000 - 360 * pi) && store.project.features.count == 2, "preview \(store.issue ?? "") \(previewed)")
    store.apply(line)
    try await wait()
    expect(store.issue == nil && near(store.bodies.last!.volume, 60000 - 360 * pi), "applied \(store.issue ?? "")")
    let step = try Kernel.export(store.project, body: line.id, stl: false, deflection: 0.05)
    let imported = try Kernel.importSTEP(step)
    let exported = try volume(Project(features: [Feature(operation: .imported(imported))]))
    expect(near(exported, 60000 - 360 * pi), "STEP")
    store.moveHistory(back: true)
    try await wait()
    expect(store.project.features.count == 2, "one undo")

    // The editor opens for every kind of distribution.
    for kind in Distribution.Kind.allCases {
        var pattern = Distribution()
        (pattern.kind, pattern.path) = (kind, outline.id)
        var previews = 0
        let editor = EditFields(feature: Feature(operation: .featurePattern(seed: drill.id, distribution: pattern)), sketch: nil, isNew: true,
                                bodies: store.bodies, variables: nil, canPreview: true, canApply: true, reach: store.reach,
                                soloStep: .constant(nil), preview: { _ in previews += 1 }, invalidatePreview: {},
                                curves: [(outline.id, "Perfil")]) { _ in }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: editor)
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(100))
        window.close()
    }

    // Proposals of the assistant and MCP.
    func proposal(_ item: String) throws -> Project {
        let json = "[\(item)]"
        return try Project(features: [plate, outline, corner]).applying(JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8)))
    }
    let head = #""target":"\#(corner.id.uuidString)","resultRef":"p","name":"Patrón""#
    let asked: [(String, Double)] = [
        (#"{"type":"linear_feature_pattern",\#(head),"count":3,"axis":"X","distanceMm":15}"#, 270),
        (#"{"type":"circular_feature_pattern",\#(head),"count":4,"axis":"Z","degrees":360,"pivotMm":[\#(low.x + 40),\#(low.y + 30),0]}"#, 360),
        (#"{"type":"curve_feature_pattern",\#(head),"count":4,"tool":"\#(outline.id.uuidString)","follow":false,"reversed":false}"#, 360),
        (#"{"type":"mirror_feature",\#(head),"axis":"X","offsetMm":\#(low.x + 50)}"#, 180)]
    for (item, area) in asked {
        let made = try volume(try proposal(item))
        expect(near(made, 60000 - area * pi), "proposal \(item) \(made)")
    }
    let proposed = try open(try proposal(asked[0].0)).project
    let change = #"[{"type":"set_parameter","featureId":"\#(proposed.features.last!.id.uuidString)","parameter":"distance","valueMm":10}]"#
    let changed = try open(try proposed.applying(JSONDecoder().decode([AgentOperation].self, from: Data(change.utf8)))).project
    guard case .featurePattern(_, let moved) = changed.features.last!.operation else { fatalError() }
    expect(moved.spacing == 10, "set_parameter")
    print("Feature patterns: line, circle, curve and mirror, reliefs, ribs, references, formulas, STEP, editor and proposals passed.")
}
