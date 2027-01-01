import OtriformEngine
import SwiftUI
import simd

// Editor of three-dimensional paths (task 28.23). The path and its rules are in Path3D.swift.

/// Orthographic camera of the editor, with the same angles as the main viewport.
struct View3D {
    var azimuth = Double.pi / 4, elevation = 0.62
    /// Points per millimetre.
    var scale = 1.0
    var center = SIMD3<Double>.zero
    var size = CGSize.zero

    var right: SIMD3<Double> { [-sin(azimuth), cos(azimuth), 0] }
    var eye: SIMD3<Double> { [cos(azimuth) * cos(elevation), sin(azimuth) * cos(elevation), sin(elevation)] }
    var up: SIMD3<Double> { cross(eye, right) }

    func point(_ p: SIMD3<Double>) -> CGPoint {
        CGPoint(x: size.width / 2 + dot(p - center, right) * scale, y: size.height / 2 - dot(p - center, up) * scale)
    }

    /// The point of the working plane through `anchor` seen at `location`. Nil when the plane is edge-on.
    func position(at location: CGPoint, plane: Plane, through anchor: SIMD3<Double>, step: Double) -> SIMD3<Double>? {
        let normal = [2, 1, 0][Int(plane.rawValue)]
        guard abs(eye[normal]) > 0.05 else { return nil }
        let origin = center + right * ((location.x - size.width / 2) / scale) + up * ((size.height / 2 - location.y) / scale)
        var result = origin + eye * ((anchor[normal] - origin[normal]) / eye[normal])
        if step > 0 { result = (result / step).rounded(.toNearestOrAwayFromZero) * step }
        result[normal] = anchor[normal]
        return result
    }

    /// Millimetres along `axis` that a drag on screen stands for. Nil when the axis points at the camera.
    func travel(_ drag: CGSize, axis: Int) -> Double? {
        let unit = SIMD2(right[axis], -up[axis]) * scale
        guard length(unit) > 0.2 * scale else { return nil }
        return dot(SIMD2(drag.width, drag.height), unit) / length_squared(unit)
    }
}

/// A point of the path, or one of the points of the spline of a side.
struct Path3DPick: Hashable {
    var point: Int
    var control: Int?
}

extension Path3D {
    var picks: [Path3DPick] {
        points.indices.flatMap { i in
            [Path3DPick(point: i)] + (points[i].spline?.points.indices.map { Path3DPick(point: i, control: $0) } ?? [])
        }
    }

    func position(_ pick: Path3DPick) -> SIMD3<Double>? {
        guard points.indices.contains(pick.point) else { return nil }
        guard let k = pick.control else { return points[pick.point].position }
        guard let list = points[pick.point].spline?.points, list.indices.contains(k) else { return nil }
        return list[k]
    }

    mutating func move(_ pick: Path3DPick, to position: SIMD3<Double>) throws {
        if let k = pick.control { try moveControl(side: pick.point, k, to: position) }
        else { try movePoint(pick.point, to: position) }
    }

    /// The existing point shown within 9 points of `location`, the dragged one aside.
    func snap(_ location: CGPoint, view: View3D, excluding: Path3DPick? = nil) -> SIMD3<Double>? {
        picks.filter { $0 != excluding }.compactMap { position($0) }
            .map { (p: $0, d: hypot(view.point($0).x - location.x, view.point($0).y - location.y)) }
            .filter { $0.d < 9 }.min { $0.d < $1.d }?.p
    }

    /// Joints next to a spline without the tangent mark: the sweep rejects many sharp ones.
    var sharpJoints: [Int] {
        points.indices.dropFirst().dropLast().filter {
            points[$0].tangent != true && (points[$0-1].spline != nil || points[$0].spline != nil)
        }
    }

    /// A new point in the stretch `gap` of the spline of side `i`, halfway between its neighbors.
    mutating func splitSpline(_ i: Int, gap: Int) throws {
        guard points.indices.contains(i), i < points.count - 1, let spline = points[i].spline,
              (0...spline.points.count).contains(gap) else {
            throw CADFailure.message("El tramo de la spline no existe.")
        }
        let run = [points[i].position] + spline.points + [points[i+1].position]
        try insertControl((run[gap] + run[gap+1]) / 2, side: i, at: gap)
    }
}

/// The circular sweep of a path as triangles, three positions each. Call on `Kernel.queue`.
func sweepTriangles(_ path: Path3D, radius: Double) throws -> [SIMD3<Float>] {
    var error = FXError()
    guard let shape = path.withEnginePath({ fx_sweep3($0, radius, &error) }) else { throw Kernel.failure(&error) }
    defer { fx_free_shape(shape) }
    var mesh = FXMesh()
    guard fx_mesh(shape, max(0.01, radius / 20), &mesh, &error) != 0 else { throw Kernel.failure(&error) }
    defer { fx_free_mesh(mesh) }
    return UnsafeBufferPointer(start: mesh.vertices, count: mesh.count).map { SIMD3($0.x, $0.y, $0.z) }
}

private let axisNames = ["X", "Y", "Z"]
private let axisColors: [Color] = [.red, .green, .blue]

struct Path3DEditor: View {
    /// What a new path starts with: a path has two points at least.
    static let start = try! Path3D(points: [Path3DPoint(position: .zero), Path3DPoint(position: [50, 0, 0])])

    @ObservedObject var store: Workspace
    /// Saves the path and calls the closure once the document has it.
    let apply: (Path3D, @escaping () -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: Path3D
    @State private var history: [Path3D] = []
    @State private var selected = Path3DPick(point: 0)
    @State private var adding = true
    @State private var plane = Plane.xy
    @State private var view = View3D()
    /// Millimetres from the center to the nearer border.
    @State private var span: Double
    @State private var snap = true
    @State private var entry = SIMD3<Double>.zero
    @State private var warning: String?
    @State private var drag: Drag?
    @State private var radius: Double
    @State private var showSweep = true
    @State private var sweep: [SIMD3<Float>] = []
    @State private var sweepState = ""
    @State private var ticket = 0

    private struct Drag {
        enum Kind { case move(Path3DPick), axis(Path3DPick, Int), orbit }
        let kind: Kind
        let start: Path3D
        let view: View3D
    }

    init(store: Workspace, path: Path3D, radius: Double = 2, apply: @escaping (Path3D, @escaping () -> Void) -> Void) {
        self.store = store
        self.apply = apply
        _path = State(initialValue: path)
        _radius = State(initialValue: radius)
        let (center, span) = Self.framing(path)
        _view = State(initialValue: View3D(center: center))
        _span = State(initialValue: span)
    }

    private static func framing(_ path: Path3D) -> (SIMD3<Double>, Double) {
        let all = path.picks.compactMap { path.position($0) }
        let low = all.reduce(all[0], simd_min), high = all.reduce(all[0], simd_max)
        return ((low + high) / 2, max(20, length(high - low) * 0.65))
    }

    private func fitted(_ size: CGSize) -> View3D {
        var result = view
        result.size = size
        result.scale = max(0.0001, min(size.width, size.height) / (2 * span))
        return result
    }

    private func announce(_ text: String) { AccessibilityNotification.Announcement(text).post() }

    private func fail(_ message: String) {
        warning = message
        announce(message)
    }

    /// One undo step for each accepted edit.
    private func change(_ update: (inout Path3D) throws -> Void) {
        var next = path
        do {
            try update(&next)
            warning = nil
            store.issue = nil
            guard next != path else { return }
            history = Array(history.suffix(49)) + [path]
            path = next
            clampSelection()
        } catch { fail(error.localizedDescription) }
    }

    private func clampSelection() {
        if path.position(selected) == nil { selected = Path3DPick(point: min(selected.point, path.points.count - 1)) }
    }

    private func name(_ pick: Path3DPick) -> String {
        guard let k = pick.control else { return "P\(pick.point + 1)" }
        return "P\(pick.point + 1)→P\(pick.point + 2), punto \(k + 1)"
    }

    private func text(_ p: SIMD3<Double>) -> String {
        (0..<3).map { "\(axisNames[$0]) \(p[$0].formatted(.number.precision(.fractionLength(0...3))))" }.joined(separator: " · ")
    }

    // Off the main thread and once the path rests. Without async functions: the path holds SIMD3 (Swift 6.4).
    private func preview() {
        ticket += 1
        let asked = ticket, subject = path, size = radius
        guard showSweep else { sweep = []; sweepState = ""; return }
        guard drag == nil else { return } // The last sweep stays in view until the drag ends.
        sweepState = "Calculando el barrido…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard asked == ticket else { return }
            Kernel.queue.async {
                let result = Result { try sweepTriangles(subject, radius: size) }
                DispatchQueue.main.async {
                    guard asked == ticket else { return }
                    switch result {
                    case .success(let found): (sweep, sweepState) = (found, "")
                    case .failure(let error):
                        (sweep, sweepState) = ([], "El barrido no es válido: \(error.localizedDescription)")
                        announce(sweepState)
                    }
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Trayectoria 3D", systemImage: "point.3.connected.trianglepath.dotted").font(.headline)
                Spacer()
                Picker("Herramienta", selection: $adding) {
                    Text("Añadir puntos").tag(true)
                    Text("Seleccionar").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                Picker("Plano de trabajo", selection: $plane) {
                    ForEach(Plane.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).frame(width: 260)
                Toggle("Rejilla", isOn: $snap).help("Ajustar a milímetros enteros al hacer clic o arrastrar")
                Menu("Vista") {
                    Button("Isométrica") { (view.azimuth, view.elevation) = (.pi / 4, 0.62) }
                    Button("Superior (XY)") { (view.azimuth, view.elevation) = (-.pi / 2, .pi / 2) }
                    Button("Frontal (XZ)") { (view.azimuth, view.elevation) = (-.pi / 2, 0) }
                    Button("Lateral (YZ)") { (view.azimuth, view.elevation) = (0, 0) }
                }.fixedSize()
            }
            HStack(alignment: .top, spacing: 16) {
                drawing
                ScrollView { panel }.frame(width: 280)
            }
            if let error = warning ?? store.issue {
                Text(error).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Deshacer", systemImage: "arrow.uturn.backward") {
                    if let previous = history.popLast() {
                        path = previous
                        clampSelection()
                        warning = nil
                        store.issue = nil
                    }
                }.disabled(history.isEmpty).keyboardShortcut("z")
                Button("Alejar", systemImage: "minus.magnifyingglass") { span = min(20000, span * 1.5) }
                Button("Acercar", systemImage: "plus.magnifyingglass") { span = max(1, span / 1.5) }
                Button("Ajustar") { (view.center, span) = Self.framing(path) }
                Spacer()
                Button("Cancelar") { store.issue = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aplicar trayectoria") {
                    store.issue = nil
                    warning = nil
                    apply(path) { dismiss() }
                }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20).frame(minWidth: 860, idealWidth: 980, minHeight: 560, idealHeight: 660)
        .disabled(store.busy).interactiveDismissDisabled()
        .onChange(of: path, initial: true) { _, _ in preview() }
        .onChange(of: radius) { _, _ in preview() }
        .onChange(of: showSweep) { _, _ in preview() }
        .onChange(of: drag == nil) { _, _ in preview() }
    }

    // MARK: Drawing

    private var drawing: some View {
        GeometryReader { proxy in
            let shown = fitted(proxy.size)
            Canvas { context, _ in
                drawGrid(&context, shown)
                drawSweep(&context, shown)
                drawPath(&context, shown)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dragged($0, shown) }
                .onEnded { ended($0, shown) })
            .overlay(alignment: .bottomLeading) {
                Text(adding ? "Clic: añadir en \(plane.title) · arrastrar el fondo: girar" : "Arrastra un punto o un eje · arrastrar el fondo: girar")
                    .font(.caption).padding(6).background(.regularMaterial).allowsHitTesting(false)
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel("Trayectoria 3D de \(path.points.count) puntos, \(path.points.count { $0.spline != nil }) splines. Seleccionado \(name(selected)): \(text(path.position(selected) ?? .zero)). Edita las coordenadas en el panel.")
        }.background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).clipped()
    }

    private func handle(_ axis: Int, _ shown: View3D) -> (from: CGPoint, to: CGPoint)? {
        guard let p = path.position(selected) else { return nil }
        var unit = SIMD3<Double>.zero
        unit[axis] = 1
        let from = shown.point(p), to = shown.point(p + unit * (48 / shown.scale))
        return hypot(to.x - from.x, to.y - from.y) < 10 ? nil : (from, to)
    }

    private func dragged(_ value: DragGesture.Value, _ shown: View3D) {
        func near(_ at: CGPoint) -> Bool { hypot(at.x - value.startLocation.x, at.y - value.startLocation.y) < 10 }
        if drag == nil {
            let kind: Drag.Kind
            if let axis = (0..<3).first(where: { handle($0, shown).map { near($0.to) } == true }) {
                kind = .axis(selected, axis)
            } else if let pick = path.picks.first(where: { near(shown.point(path.position($0)!)) }) {
                selected = pick
                kind = .move(pick)
            } else {
                kind = .orbit
            }
            drag = Drag(kind: kind, start: path, view: shown)
        }
        guard let drag, hypot(value.translation.width, value.translation.height) >= 3 else { return }
        var next = drag.start
        do {
            switch drag.kind {
            case .orbit:
                view.azimuth = drag.view.azimuth - value.translation.width * 0.009
                view.elevation = min(.pi / 2, max(-.pi / 2, drag.view.elevation + value.translation.height * 0.009))
                return
            case .axis(let pick, let axis):
                guard let from = drag.start.position(pick), let mm = drag.view.travel(value.translation, axis: axis) else { return }
                var to = from
                to[axis] += snap ? mm.rounded() : mm
                try next.move(pick, to: to)
            case .move(let pick):
                guard let from = drag.start.position(pick) else { return }
                guard let to = drag.start.snap(value.location, view: drag.view, excluding: pick)
                        ?? drag.view.position(at: value.location, plane: plane, through: from, step: snap ? 1 : 0) else {
                    fail("El plano \(plane.title) se ve de canto: gira la vista.")
                    return
                }
                try next.move(pick, to: to)
            }
            path = next
            warning = nil
        } catch { warning = error.localizedDescription } // The path stays at the last valid position.
    }

    private func ended(_ value: DragGesture.Value, _ shown: View3D) {
        defer { drag = nil }
        guard let drag else { return }
        if path != drag.start {
            history = Array(history.suffix(49)) + [drag.start]
            store.issue = nil
        }
        guard adding, case .orbit = drag.kind, hypot(value.translation.width, value.translation.height) < 3 else { return }
        // The new point lies on the working plane through the end of the path.
        guard let p = path.snap(value.location, view: shown)
                ?? shown.position(at: value.location, plane: plane, through: path.points.last!.position, step: snap ? 1 : 0) else {
            fail("El plano \(plane.title) se ve de canto: gira la vista.")
            return
        }
        append(p)
    }

    private func append(_ p: SIMD3<Double>) {
        change {
            try $0.insertPoint(p, at: $0.points.count)
            selected = Path3DPick(point: $0.points.count - 1)
        }
    }

    private func drawGrid(_ context: inout GraphicsContext, _ shown: View3D) {
        let step = SketchGrid.readableStep(for: span / 5)
        let axes = [[0, 1], [0, 2], [1, 2]][Int(plane.rawValue)]
        var anchor = path.position(selected) ?? .zero
        for axis in axes { anchor[axis] = (view.center[axis] / step).rounded() * step }
        var lines = Path()
        for k in -8...8 {
            for (a, b) in [(axes[0], axes[1]), (axes[1], axes[0])] {
                var from = anchor
                from[a] += Double(k) * step
                var to = from
                from[b] -= 8 * step
                to[b] += 8 * step
                lines.move(to: shown.point(from))
                lines.addLine(to: shown.point(to))
            }
        }
        context.stroke(lines, with: .color(.secondary.opacity(0.18)))
        for axis in 0..<3 {
            var unit = SIMD3<Double>.zero
            unit[axis] = 4 * step
            var line = Path()
            line.move(to: shown.point(.zero))
            line.addLine(to: shown.point(unit))
            context.stroke(line, with: .color(axisColors[axis].opacity(0.4)))
            context.draw(Text(axisNames[axis]).font(.caption2), at: shown.point(unit))
        }
    }

    private func drawSweep(_ context: inout GraphicsContext, _ shown: View3D) {
        let eye = SIMD3<Float>(shown.eye)
        // Painter's order: the farthest triangle first.
        let faces = stride(from: 0, to: sweep.count - 2, by: 3).map { i in
            (i: i, depth: dot(sweep[i] + sweep[i+1] + sweep[i+2], eye))
        }.sorted { $0.depth < $1.depth }
        context.drawLayer { layer in
            layer.opacity = 0.55
            for face in faces {
                let a = sweep[face.i], b = sweep[face.i+1], c = sweep[face.i+2]
                let normal = cross(b - a, c - a)
                let light = length(normal) > 0 ? Double(abs(dot(normalize(normal), eye))) : 0
                var triangle = Path()
                triangle.addLines([a, b, c].map { shown.point(SIMD3<Double>($0)) })
                triangle.closeSubpath()
                let shade = Color(hue: 0.5, saturation: 0.5, brightness: 0.3 + 0.55 * light)
                layer.fill(triangle, with: .color(shade))
                layer.stroke(triangle, with: .color(shade), lineWidth: 0.5)
            }
        }
    }

    private func drawPath(_ context: inout GraphicsContext, _ shown: View3D) {
        for i in 0..<(path.points.count - 1) {
            var line = Path()
            if let curve = path.curve(side: i) {
                line.addLines((0...96).map { shown.point(curve.evaluate(Double($0) / 96).position) })
            } else {
                line.addLines([shown.point(path.points[i].position), shown.point(path.points[i+1].position)])
            }
            context.stroke(line, with: .color(i == selected.point ? .orange : .accentColor), lineWidth: 2)
        }
        for pick in path.picks {
            let at = shown.point(path.position(pick)!)
            let chosen = pick == selected
            if let k = pick.control {
                let box = CGRect(x: at.x - 4, y: at.y - 4, width: 8, height: 8)
                // Squares are control points; circles, points the curve goes through.
                context.fill(path.points[pick.point].spline!.interpolated ? Path(ellipseIn: box) : Path(box),
                             with: .color(chosen ? .orange : .secondary))
                if chosen { context.draw(Text("\(k + 1)").font(.caption2), at: CGPoint(x: at.x + 10, y: at.y + 10)) }
            } else {
                context.fill(Path(ellipseIn: CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10)),
                             with: .color(chosen ? .orange : .accentColor))
                context.draw(Text("P\(pick.point + 1)" + (path.points[pick.point].tangent == true ? " G1" : "")).font(.caption2.bold()),
                             at: CGPoint(x: at.x + 14, y: at.y + 12))
            }
        }
        for axis in 0..<3 {
            guard let arrow = handle(axis, shown) else { continue }
            var line = Path()
            line.addLines([arrow.from, arrow.to])
            context.stroke(line, with: .color(axisColors[axis]), lineWidth: 2.5)
            context.fill(Path(ellipseIn: CGRect(x: arrow.to.x - 7, y: arrow.to.y - 7, width: 14, height: 14)), with: .color(axisColors[axis]))
            context.draw(Text(axisNames[axis]).font(.caption2.bold()).foregroundStyle(.white), at: arrow.to)
        }
    }

    // MARK: Panel

    private func fields(_ title: String, _ value: @escaping () -> SIMD3<Double>, _ set: @escaping (SIMD3<Double>) -> Void) -> some View {
        HStack {
            ForEach(0..<3, id: \.self) { axis in
                let label = "\(axisNames[axis]) \(title) (mm)"
                Text(axisNames[axis]).accessibilityHidden(true)
                TextField(label, value: Binding(get: { value()[axis] }, set: { new in
                    var next = value()
                    next[axis] = new
                    set(next)
                }), format: .number).labelsHidden().accessibilityLabel(label)
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Punto", selection: $selected) {
                ForEach(path.picks, id: \.self) { Text(name($0)).tag($0) }
            }
            fields("de \(name(selected))", { path.position(selected) ?? .zero }) { p in change { try $0.move(selected, to: p) } }
            if selected.control == nil { pointControls(selected.point) }
            if selected.point < path.points.count - 1 { sideControls(selected.point) }
            Divider()
            Text("Punto nuevo al final").font(.headline)
            fields("del punto nuevo", { entry }) { entry = $0 }
            HStack {
                Button("Añadir punto") { append(entry) }
                Menu("Copiar de") {
                    ForEach(path.picks, id: \.self) { pick in
                        Button(name(pick)) { entry = path.position(pick) ?? entry }
                    }
                }.help("Rellena las coordenadas con las de un punto existente")
            }
            if !path.sharpJoints.isEmpty {
                Divider()
                ForEach(path.sharpJoints, id: \.self) { i in
                    Text("La unión en P\(i + 1), junto a una spline, puede impedir el barrido.").font(.callout)
                    Button("Marcar tangente en P\(i + 1)") { change { try $0.setTangent(i, true) } }
                }
            }
            Divider()
            Toggle("Vista previa del barrido", isOn: $showSweep)
            LabeledContent("Radio (mm)") {
                TextField("Radio de la vista previa", value: $radius, format: .number).labelsHidden()
                    .accessibilityLabel("Radio de la vista previa en milímetros")
            }
            if !sweepState.isEmpty { Text(sweepState).font(.callout) }
        }
    }

    @ViewBuilder private func pointControls(_ i: Int) -> some View {
        if i > 0 && i < path.points.count - 1 && (path.points[i-1].spline != nil || path.points[i].spline != nil) {
            Toggle("Tangente en P\(i + 1)", isOn: Binding(get: { path.points.indices.contains(i) && path.points[i].tangent == true },
                                                         set: { on in change { try $0.setTangent(i, on) } }))
        }
        Button("Eliminar P\(i + 1)", systemImage: "trash") { change { try $0.removePoint(i) } }
            .disabled(path.points.count <= 2)
    }

    @ViewBuilder private func sideControls(_ i: Int) -> some View {
        Divider()
        Text("Lado P\(i + 1) → P\(i + 2)").font(.headline)
        if let spline = path.points[i].spline {
            Picker("Forma", selection: Binding(get: { spline.interpolated }, set: { value in
                change { var next = spline; next.interpolated = value; try $0.setSpline(i, next) }
            })) {
                Text("Por puntos de paso").tag(true)
                Text("Por puntos de control").tag(false)
            }
            if let k = selected.control, k < spline.points.count {
                Button("Insertar antes del punto \(k + 1)", systemImage: "plus.circle") {
                    change { try $0.splitSpline(i, gap: k) }
                }
                Button("Insertar después del punto \(k + 1)", systemImage: "plus.circle") {
                    change { try $0.splitSpline(i, gap: k + 1) }
                }
                Button("Eliminar punto \(k + 1) de la spline", systemImage: "trash") { change { try $0.removeControl(side: i, k) } }
            } else {
                Button("Añadir punto a la spline", systemImage: "plus.circle") {
                    change { try $0.splitSpline(i, gap: spline.points.count) }
                }
            }
            Button("Convertir en recta") { change { try $0.setSpline(i, nil) } }
        } else {
            Button("Convertir en spline") {
                change { try $0.insertControl(($0.points[i].position + $0.points[i+1].position) / 2, side: i, at: 0) }
                if path.points[i].spline != nil { selected = Path3DPick(point: i, control: 0) }
            }
            Button("Insertar punto en medio", systemImage: "plus.circle") {
                change {
                    try $0.insertPoint(($0.points[i].position + $0.points[i+1].position) / 2, at: i + 1)
                    selected = Path3DPick(point: i + 1)
                }
            }
        }
    }
}
