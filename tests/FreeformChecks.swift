import AppKit
import simd
import SwiftUI

/// Phase 29, fifth delivery: a section carried along a path, and a solid through several with guides.
@MainActor
func checkFreeform() async throws {
    func expect(_ condition: Bool, _ message: String) { precondition(condition, "Barrido y transición: \(message)") }
    func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.05) -> Bool { abs(a - b) <= tolerance }
    func open(_ project: Project) throws -> (project: Project, bodies: [Body], stops: [UUID: StepStop]) { try Kernel.regenerate(project) }
    func volume(_ project: Project) throws -> Double {
        let made = try open(project)
        expect(made.stops.isEmpty, "stopped \(made.stops.values.map(\.message))")
        return made.bodies.last!.volume
    }
    func sketch(_ plane: Plane, _ points: [SIMD2<Double>], open path: Bool = false) -> Feature {
        var drawn = PolygonSketch(openPath: path, vertices: points.map { SketchVertex(position: $0) })
        drawn.plane = plane
        return Feature(operation: .polygon(drawn))
    }
    func course(_ points: [SIMD3<Double>]) throws -> Feature {
        Feature(operation: .path3D(try Path3D(points: points.map { Path3DPoint(position: $0) })))
    }

    // A rectangle of 8 by 5 mm along 100 mm, in space or drawn.
    let rectangle = sketch(.yz, [[0, 0], [8, 0], [8, 5], [0, 5]])
    let line = try course([[0, 0, 0], [100, 0, 0]]), flat = sketch(.xy, [[0, 0], [100, 0]], open: true)
    for path in [line, flat] {
        let sweep = Feature(operation: .profileSweep(section: SectionUse(sketch: rectangle.id), path: path.id))
        let made = try volume(Project(features: [rectangle, path, sweep]))
        expect(near(made, 4000), "sweep \(made)")
    }
    let upright = sketch(.xy, [[0, 0], [8, 0], [8, 5], [0, 5]])
    do {
        _ = try volume(Project(features: [upright, line, Feature(operation: .profileSweep(section: SectionUse(sketch: upright.id), path: line.id))]))
        expect(false, "a section along the path")
    } catch { expect(error.localizedDescription.contains("perpendicular"), error.localizedDescription) }

    // Three squares, and guides through their corners.
    let squares = [5.0, 7.5, 10].map { h in sketch(.xy, [[-h, -h], [h, -h], [h, h], [-h, h]]) }
    let guides = try [[-1.0, -1], [1, -1], [1, 1], [-1, 1]].map { c in
        try course([5.0, 7.5, 10].enumerated().map { i, h in SIMD3(h * c[0], h * c[1], 15 * Double(i)) })
    }
    let uses = squares.enumerated().map { SectionUse(sketch: $0.element.id, offset: 15 * Double($0.offset)) }
    let loft = Feature(operation: .guidedLoft(sections: uses, guides: guides.map(\.id)))
    let guided = Project(features: squares + guides + [loft])
    let made = try open(guided)
    expect(made.stops.isEmpty && near(made.bodies.last!.volume, 7000, 0.01) && made.project.schemaVersion == 21
           && loft.operation.inputs == squares.map(\.id) + guides.map(\.id), "guided \(made.bodies.last?.volume ?? 0) \(made.stops)")
    let plain = try volume(Project(features: squares + [Feature(operation: .guidedLoft(sections: uses, guides: []))]))
    expect(near(plain, 7000, 100), "plain \(plain)")

    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data = try encoder.encode(made.project)
    let read = try JSONDecoder().decode(Project.self, from: data)
    let again = try encoder.encode(read), reopened = try volume(read)
    expect(again == data && near(reopened, 7000, 0.01), "reopened")

    // A change of a section reaches the transition; an edge keeps its name, and loses it when its guide is gone.
    let top = made.bodies.last!
    let rim = top.nearestEdge(to: SIMD3<Float>(0, 10, 30), within: 0.5)!
    let detail = Feature(operation: .detail(loft.id, Detail(kind: .chamfer, face: 0, edge: rim), 0.5))
    var rounded = guided
    rounded.features.append(detail)
    let full = try open(rounded)
    expect(full.stops.isEmpty, "chamfer on the transition \(full.stops)")
    var fewer = full.project
    fewer.features[fewer.features.count - 2].operation = .guidedLoft(sections: uses, guides: Array(guides.map(\.id).prefix(2)))
    let lost = try Kernel.regenerate(fewer, from: full.project)
    expect(lost.stops[detail.id] != nil, "a guide taken away \(lost.stops)")

    // Circles, and a section drawn on a face.
    let circle = Feature(operation: .sketch(.xy, true, 0, 0, 5, 0))
    let tube = try volume(Project(features: [circle, Feature(operation: .guidedLoft(sections: [SectionUse(sketch: circle.id), SectionUse(sketch: circle.id, offset: 10)], guides: []))]))
    expect(near(tube, 250 * .pi), "circles \(tube)")
    let block = Feature(operation: .box(20, 20, 5))
    let slab = try Kernel.bodies(Project(features: [block]))[0]
    let up = slab.faceNumbers.first { slab.face($0)!.normal.z > 0.9 }!
    var marked = PolygonSketch(vertices: [[-4, -4], [4, -4], [4, 4], [-4, 4]].map { SketchVertex(position: $0) })
    marked.support = SketchSupport(body: block.id, face: up)
    let drawn = Feature(operation: .polygon(marked))
    let column = try volume(Project(features: [block, drawn, Feature(operation: .guidedLoft(sections: [SectionUse(sketch: drawn.id), SectionUse(sketch: drawn.id, offset: 10)], guides: []))]))
    expect(near(column, 640), "on a face \(column)")

    // The window: preview, apply, one undo and STEP.
    let store = Workspace()
    func wait() async throws { while store.busy { try await Task.sleep(for: .milliseconds(10)) } }
    for step in squares + guides {
        store.apply(step)
        try await wait()
    }
    store.previewFeature(loft)
    try await wait()
    let previewed = store.featurePreview?.last?.volume ?? 0
    expect(near(previewed, 7000, 0.01), "preview \(store.issue ?? "") \(previewed)")
    store.apply(loft)
    try await wait()
    expect(store.issue == nil && near(store.bodies.last!.volume, 7000, 0.01), "applied \(store.issue ?? "")")
    let step = try Kernel.export(store.project, body: loft.id, stl: false, deflection: 0.05)
    let imported = try Kernel.importSTEP(step)
    let exported = try volume(Project(features: [Feature(operation: .imported(imported))]))
    expect(near(exported, 7000, 0.01), "STEP \(exported)")
    store.moveHistory(back: true)
    try await wait()
    expect(store.project.features.count == 7, "one undo")

    // The inspectors open.
    let sketches = squares.map { FreeformFields.Sketch(id: $0.id, name: "Boceto", points: 4) }
    for operation in [loft.operation, .profileSweep(section: SectionUse(sketch: rectangle.id), path: line.id)] {
        let editor = EditFields(feature: Feature(operation: operation), sketch: nil, isNew: true, bodies: store.bodies, variables: nil,
                                canPreview: true, canApply: true, reach: store.reach, soloStep: .constant(nil), preview: { _ in },
                                invalidatePreview: {}, sectionSketches: sketches, routes: [FreeformFields.Sketch(id: line.id, name: "Recta")],
                                drawn: Dictionary(squares.map { ($0.id, $0.operation) }, uniquingKeysWith: { $1 })) { _ in }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: editor)
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(100))
        window.close()
    }

    // Proposals of the assistant and MCP.
    func proposal(_ base: [Feature], _ item: String) throws -> Project {
        try Project(features: base).applying(JSONDecoder().decode([AgentOperation].self, from: Data("[\(item)]".utf8)))
    }
    let swept = try volume(try proposal([rectangle, line], #"{"type":"profile_sweep","target":"\#(rectangle.id.uuidString)","tool":"\#(line.id.uuidString)","offsetMm":0,"resultRef":"s","name":"Conducto"}"#))
    expect(near(swept, 4000), "proposed sweep \(swept)")
    func list(_ ids: [Feature]) -> String { ids.map { "\"\($0.id.uuidString)\"" }.joined(separator: ",") }
    let joined = try volume(try proposal(squares + guides, #"{"type":"guided_loft","sectionIds":[\#(list(squares))],"offsetsMm":[0,15,30],"guideIds":[\#(list(guides))],"resultRef":"l","name":"Tolva"}"#))
    expect(near(joined, 7000, 0.01), "proposed loft \(joined)")
    print("Free sweep and guided loft: volumes, guides, references, faces, STEP, editor and proposals passed.")
}
