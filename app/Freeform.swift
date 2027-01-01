import Foundation
import OtriformEngine
import simd
import SwiftUI

/// A closed sketch as one section of a sweep or of a transition.
struct SectionUse: Codable, Equatable {
    var sketch: UUID
    /// The region of a sketch with several.
    var region: [UUID]?
    /// Moved along the axis its plane is normal to, or out of the face it is drawn on.
    var offset = 0.0
    /// The point of the sketch where it begins; chosen from the section before when nil.
    var start: Int?
    var reversed: Bool?
}

/// A section as the engine takes it: the points are in the axes of its plane.
struct PlacedSection {
    let origin: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>
    let points: [FXPoint], splines: [SplineSide], circle: FXBore?, start: Int, reversed: Bool
    /// Where each point of the contour is in space.
    var corners: [SIMD3<Double>] { points.map { origin + u * $0.u + v * $0.v } }
    var centre: SIMD3<Double> {
        if let circle { return origin + u * circle.u + v * circle.v }
        return corners.reduce(.zero, +) / Double(max(1, corners.count))
    }
}

extension Array where Element == PlacedSection {
    /// The point where each section begins: the one asked for, or the one placed most like the start before.
    func starts() -> [Int] {
        var result: [Int] = [], before = SIMD3<Double>.zero
        for (i, section) in enumerated() {
            let corners = section.corners, centre = section.centre
            var chosen = section.start
            if !corners.indices.contains(chosen) {
                chosen = i == 0 ? 0 : corners.indices.min { length(corners[$0] - centre - before) < length(corners[$1] - centre - before) - 1e-9 } ?? 0
            }
            before = corners.isEmpty ? .zero : corners[chosen] - centre
            result.append(chosen)
        }
        return result
    }
}

enum Freeform {
    /// `frame` gives the origin and axes of a face of a body, for sketches drawn on one.
    static func place(_ use: SectionUse, in sketches: [UUID: Operation],
                      frame: (SketchSupport) throws -> FXFrame) throws -> PlacedSection {
        var profile: PolygonSketch
        switch sketches[use.sketch] {
        case .polygon(let drawn) where !drawn.isPath: profile = drawn
        case let other?:
            guard let plain = other.section else { throw CADFailure.message("Una sección debe ser un boceto cerrado.") }
            profile = plain
        case nil: throw CADFailure.message("El boceto de una sección no está disponible.")
        }
        guard abs(use.offset) <= 10000 else { throw CADFailure.message("Desfase fuera de rango.") }
        let region = try profile.solid(use.region)
        let bores = region?.bores ?? profile.bores
        var points: [FXPoint] = [], splines: [SplineSide] = []
        if let region {
            guard region.loops.count <= 1, region.loops.count + bores.count == 1 else { throw CADFailure.message("Una sección no puede tener huecos.") }
            (points, splines) = (region.loops.first ?? [], region.splines.first ?? [])
        } else {
            guard bores.count + (profile.points.isEmpty ? 0 : 1) == 1 else { throw CADFailure.message("Una sección es un solo contorno sin huecos.") }
            (points, splines) = (profile.points, profile.loops.first?.splines ?? [])
        }
        let origin: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>, out: SIMD3<Double>
        if let support = profile.support {
            let face = try frame(support)
            (origin, u, v) = (SIMD3(face.origin.x, face.origin.y, face.origin.z), SIMD3(face.u.x, face.u.y, face.u.z), SIMD3(face.v.x, face.v.y, face.v.z))
            out = simd_cross(u, v)
        } else {
            origin = .zero
            switch profile.plane {
            case .xy: (u, v, out) = ([1, 0, 0], [0, 1, 0], [0, 0, 1])
            case .xz: (u, v, out) = ([1, 0, 0], [0, 0, 1], [0, 1, 0])
            case .yz: (u, v, out) = ([0, 1, 0], [0, 0, 1], [1, 0, 0])
            }
        }
        return PlacedSection(origin: origin + out * use.offset, u: u, v: v, points: points, splines: splines,
                             circle: points.isEmpty ? bores.first : nil, start: use.start ?? -1, reversed: use.reversed == true)
    }

    /// Lends the sections to the engine while `body` runs.
    static func withSections<T>(_ sections: [PlacedSection], starts: [Int], _ body: ([FXSection]) throws -> T) rethrows -> T {
        var result: [FXSection] = []
        func next(_ i: Int) throws -> T {
            guard i < sections.count else { return try body(result) }
            let s = sections[i]
            return try PolygonSketch.withEngineLoops(s.points.isEmpty ? [] : [s.points], s.points.isEmpty ? [] : [s.splines]) { loops in
                let frame = FXFrame(origin: FXVector(x: s.origin.x, y: s.origin.y, z: s.origin.z),
                                    u: FXVector(x: s.u.x, y: s.u.y, z: s.u.z), v: FXVector(x: s.v.x, y: s.v.y, z: s.v.z))
                result.append(FXSection(frame: frame, loop: loops.first ?? FXLoop(), circle: s.circle ?? FXBore(),
                                        round: s.circle == nil ? 0 : 1, start: Int32(s.circle == nil ? starts[i] : -1),
                                        reversed: s.reversed ? 1 : 0))
                return try next(i + 1)
            }
        }
        return try next(0)
    }

    /// Lends the paths and guides to the engine while `body` runs.
    static func withRoutes<T>(_ ids: [UUID], in sketches: [UUID: Operation], _ body: ([FXRoute]) throws -> T) throws -> T {
        var result: [FXRoute] = []
        func next(_ i: Int) throws -> T {
            guard i < ids.count else { return try body(result) }
            switch sketches[ids[i]] {
            case .path3D(let path):
                return try path.withEnginePath { space in
                    result.append(FXRoute(plane: 0, flat: nil, space: space))
                    return try next(i + 1)
                }
            case .polygon(let path) where path.isPath && path.support == nil:
                return try PolygonSketch.withEngineLoops([path.points], [path.pathSplines]) { loops in
                    try loops.withUnsafeBufferPointer { flat in
                        result.append(FXRoute(plane: path.plane.rawValue, flat: flat.baseAddress, space: nil))
                        return try next(i + 1)
                    }
                }
            default:
                throw CADFailure.message("Una trayectoria o guía debe ser una trayectoria abierta en un plano principal o en el espacio.")
            }
        }
        return try next(0)
    }
}

extension Operation {
    var sections: [SectionUse] {
        switch self {
        case .profileSweep(let section, _): [section]
        case .guidedLoft(let sections, _): sections
        default: []
        }
    }
}

/// The inspector of a free sweep and of a guided transition.
struct FreeformFields: View {
    struct Sketch: Identifiable {
        let id: UUID
        let name: String
        var regions: [UUID] = []
        var points = 0
    }
    @Binding var operation: Operation
    var sketches: [Sketch]
    var paths: [Sketch]

    private var sections: [SectionUse] { operation.sections }

    private func set(_ sections: [SectionUse]) {
        switch operation {
        case .profileSweep(_, let path): if let first = sections.first { operation = .profileSweep(section: first, path: path) }
        case .guidedLoft(_, let guides): operation = .guidedLoft(sections: sections, guides: guides)
        default: break
        }
    }

    private func change(_ i: Int, _ edit: (inout SectionUse) -> Void) {
        var next = sections
        guard next.indices.contains(i) else { return }
        edit(&next[i])
        set(next)
    }

    private func move(_ i: Int, by step: Int) {
        var next = sections
        next.swapAt(i, i + step)
        set(next)
    }

    @ViewBuilder private func row(_ i: Int) -> some View {
        let use = sections[i], sketch = sketches.first { $0.id == use.sketch }
        Picker("Sección \(i + 1)", selection: Binding(get: { use.sketch }, set: { id in change(i) { ($0.sketch, $0.region, $0.start) = (id, nil, nil) } })) {
            ForEach(sketches) { Text($0.name).tag($0.id) }
        }
        if let sketch, sketch.regions.count > 1 {
            Picker("Región", selection: Binding(get: { use.region?.first }, set: { id in change(i) { $0.region = id.map { [$0] } } })) {
                Text("Sin elegir").tag(UUID?.none)
                ForEach(Array(sketch.regions.enumerated()), id: \.element) { Text("Región \($0.offset + 1)").tag(Optional($0.element)) }
            }
        }
        TextField("Desfase (mm)", value: Binding(get: { use.offset }, set: { value in change(i) { $0.offset = value } }), format: .number)
        if case .guidedLoft = operation {
            if let sketch, sketch.points > 0 {
                Picker("Punto inicial", selection: Binding(get: { use.start }, set: { value in change(i) { $0.start = value } })) {
                    Text("Automático").tag(Int?.none)
                    ForEach(0..<sketch.points, id: \.self) { Text("\($0 + 1)").tag(Optional($0)) }
                }
            }
            Toggle("Invertir sentido", isOn: Binding(get: { use.reversed == true }, set: { on in change(i) { $0.reversed = on ? true : nil } }))
            HStack {
                Button("Subir sección \(i + 1)", systemImage: "arrow.up") { move(i, by: -1) }.disabled(i == 0)
                Button("Bajar sección \(i + 1)", systemImage: "arrow.down") { move(i, by: 1) }.disabled(i == sections.count - 1)
                Button("Quitar sección \(i + 1)", systemImage: "minus.circle") { set(sections.enumerated().filter { $0.offset != i }.map(\.element)) }
                    .disabled(sections.count <= 2)
            }.labelStyle(.iconOnly)
        }
    }

    var body: some View {
        ForEach(sections.indices, id: \.self) { row($0) }
        switch operation {
        case .profileSweep(let section, let path):
            Picker("Trayectoria", selection: Binding(get: { path }, set: { operation = .profileSweep(section: section, path: $0) })) {
                ForEach(paths) { Text($0.name).tag($0.id) }
            }
        case .guidedLoft(let list, let guides):
            Menu("Añadir sección") {
                ForEach(sketches) { sketch in
                    Button(sketch.name) { operation = .guidedLoft(sections: list + [SectionUse(sketch: sketch.id, offset: (list.last?.offset ?? 0) + 10)], guides: guides) }
                }
            }
            Section("Guías") {
                if paths.isEmpty { Text("No hay trayectorias abiertas").foregroundStyle(.secondary) }
                ForEach(paths) { path in
                    Toggle(path.name, isOn: Binding(get: { guides.contains(path.id) }, set: { on in
                        operation = .guidedLoft(sections: list, guides: on ? guides + [path.id] : guides.filter { $0 != path.id })
                    }))
                }
            }
        default: EmptyView()
        }
    }
}
