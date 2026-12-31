import SwiftUI
import simd

struct PolygonEditor: View {
    @ObservedObject var store: Workspace
    let feature: Feature
    let triangles: [SIMD2<Double>]
    @Environment(\.dismiss) private var dismiss
    @State private var sketch: PolygonSketch
    @State private var selected = 0
    @State private var trimDistance = 1.0
    @State private var snap = true
    @State private var dimensions = true
    @State private var span: Double
    @State private var warning: String?
    @State private var dragStart: PolygonSketch?
    @State private var dragging: Int?
    @State private var history: [PolygonSketch] = []
    @State private var rejected: PolygonSketch?
    @State private var diagnosis: SketchDiagnosis?
    @State private var diagnosisTicket = 0
    @State private var constraining = false
    @State private var picks: [SketchPick] = []
    /// Where the dragged point is asked to go next, while another position is being solved.
    @State private var dragTarget: (vertex: Int, to: SIMD2<Double>)?
    @State private var solving = false
    @State private var released = true
    @State private var edition = 0

    init(store: Workspace, feature: Feature, profile: PolygonSketch, triangles: [SIMD2<Double>] = []) {
        self.triangles = triangles
        self.store = store
        self.feature = feature
        var profile = profile
        profile.identify(in: feature.id) // Constraints need every point and opening named.
        _sketch = State(initialValue: profile)
        _span = State(initialValue: Self.extent(profile, triangles))
    }

    private static func extent(_ profile: PolygonSketch, _ triangles: [SIMD2<Double>]) -> Double {
        let radius = (profile.vertices.map(\.position) + triangles).map { max(abs($0.x), abs($0.y)) }.max() ?? 60
        return max(1, radius * 1.15)
    }

    private func change(_ update: (inout PolygonSketch) throws -> Void) {
        endDrag()
        var next = sketch
        do {
            try update(&next)
            try next.solveRelations()
            warning = nil
            rejected = nil
            store.issue = nil
            guard next != sketch else { return }
            history = Array(history.suffix(49)) + [sketch]
            sketch = next
        } catch {
            warning = error.localizedDescription
            rejected = next == sketch ? nil : next
        }
    }

    // A failed solve of 128 vertices takes some 75 ms: drags are solved away from the main thread,
    // one at a time and only for the latest position.
    private func solveDrag() {
        guard !solving, let goal = dragTarget else { return }
        dragTarget = nil
        solving = true
        let base = sketch, asked = edition
        DispatchQueue.global(qos: .userInteractive).async {
            let result = Result {
                var next = base
                try next.move(goal.vertex, to: goal.to)
                try next.solveRelations()
                return next
            }
            DispatchQueue.main.async {
                solving = false
                if asked == edition {
                    switch result {
                    case .success(let next): (sketch, warning, rejected, store.issue) = (next, nil, nil, nil)
                    case .failure(let error): warning = error.localizedDescription
                    }
                    if released && dragTarget == nil { endDrag() }
                }
                solveDrag()
            }
        }
    }

    /// One undo step for a whole drag. Whatever is still being solved for it is discarded.
    private func endDrag() {
        edition += 1
        dragTarget = nil
        if let dragStart, dragStart != sketch { history = Array(history.suffix(49)) + [dragStart] }
        dragStart = nil
    }

    // Off the main thread and only once the sketch rests, so dragging 128 vertices stays fluid.
    // Without async functions: the sketch holds SIMD3 (see README-INTEGRACION.md, Swift 6.4).
    private func diagnose(_ subject: PolygonSketch) {
        diagnosisTicket += 1
        let ticket = diagnosisTicket
        diagnosis = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard ticket == diagnosisTicket else { return }
            DispatchQueue.global().async {
                let result = subject.diagnose()
                DispatchQueue.main.async {
                    guard ticket == diagnosisTicket else { return }
                    diagnosis = result
                    AccessibilityNotification.Announcement(SketchStatus(result, discarded: rejected != nil).text).post()
                }
            }
        }
    }

    private var status: some View {
        let status = SketchStatus(diagnosis, discarded: rejected != nil)
        return VStack(alignment: .leading, spacing: 4) {
            if sketch.vertices.isEmpty {
                Text("Sin geometría").foregroundStyle(.secondary)
            } else {
                Label(status.text, systemImage: status.icon).font(.headline).foregroundStyle(status.color)
                if let diagnosis, status.state != .defined && status.state != .under {
                    let unsettled = rejected != nil && diagnosis.freedom != nil
                    ForEach(unsettled ? ["Las reglas calculadas son compatibles, pero el ajuste no terminó."]
                            : Array(diagnosis.lines(for: rejected ?? sketch).dropFirst(status.state == .redundant ? 1 : 0)), id: \.self) { Text($0).font(.callout) }
                }
                Text("Diagnóstico local. Puede variar con tramos alineados.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label(sketch.isPath ? "Trayectoria" : "Perfil libre", systemImage: "pencil.and.outline").font(.headline)
                Spacer()
                if !sketch.isPath && sketch.vertices.isEmpty {
                    Menu("Plantilla") {
                        Button("Ranura") { change { $0.vertices = PolygonSketch.slot.vertices } }
                        ForEach(3...12, id: \.self) { n in
                            Button("Polígono de \(n) lados") {
                                change { $0.vertices = PolygonSketch.regular(n).vertices }
                            }
                        }
                    }.fixedSize()
                }
                if sketch.support != nil {
                    Text(sketch.planeName + " · Origen en el centro de área").font(.caption)
                } else {
                    Picker("Plano", selection: Binding(get: { sketch.plane }, set: { plane in
                        change { $0.plane = plane }
                    })) {
                        ForEach(Plane.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).frame(width: 205)
                }
                Divider().frame(height: 18)
                Toggle("Rejilla", isOn: $snap).help("Ajustar vértices a la cuadrícula")
                Toggle("Cotas", isOn: $dimensions)
            }
            HStack(alignment: .top, spacing: 16) {
                drawing
                VStack(alignment: .leading, spacing: 10) {
                    status
                    Picker("Panel", selection: $constraining) {
                        Text("Dibujar").tag(false)
                        Text("Restringir").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    ScrollView {
                        if constraining {
                            ConstraintPanel(sketch: sketch, shown: rejected ?? sketch, diagnosis: diagnosis,
                                            formulas: feature.formulas ?? [:], picks: $picks) { change($0) }
                        } else { geometry }
                    }
                }.frame(width: 250)
            }
            if let error = warning ?? store.issue {
                Text(error).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Deshacer", systemImage: "arrow.uturn.backward") {
                    endDrag()
                    if let previous = history.popLast() {
                        sketch = previous
                        selected = max(0, previous.vertices.count - 1)
                        store.issue = nil
                        warning = nil
                        rejected = nil
                    }
                }.disabled(history.isEmpty)
                Button("Alejar", systemImage: "minus.magnifyingglass") { span = min(12000, span * 1.5) }
                Button("Acercar", systemImage: "plus.magnifyingglass") { span = max(0.1, span / 1.5) }
                Button("Ajustar") { span = Self.extent(sketch, triangles) }
                Spacer()
                Button("Cancelar") { store.issue = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aplicar boceto") {
                    var result = feature
                    result.operation = .polygon(sketch)
                    result.formulas = feature.formulas(keeping: sketch)
                    store.issue = nil
                    warning = nil
                    store.apply(result) { dismiss() }
                }.buttonStyle(.borderedProminent).disabled(solving || sketch.vertices.count < (sketch.isPath ? 2 : 3))
            }
        }
        .padding(20).frame(minWidth: 810, idealWidth: 940, minHeight: 530, idealHeight: 620)
        .disabled(store.busy).interactiveDismissDisabled()
        .onChange(of: rejected ?? sketch, initial: true) { _, subject in diagnose(subject) }
        .onChange(of: sketch) { _, next in
            let existing = Set(next.pickable)
            picks.removeAll { !existing.contains($0) }
        }
    }

    private var geometry: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vértices · \(sketch.vertices.count)").font(.headline)
            if sketch.vertices.indices.contains(selected) {
                controls(selected).id(selected)
            } else {
                Text("Haz clic en la cuadrícula para colocar el primer punto.").foregroundStyle(.secondary)
            }
            Divider()
            Button("Añadir hueco",systemImage: "plus.circle") {
                change { $0.openings.append([0,0,2]) }
            }.disabled(sketch.openings.count >= 32 || sketch.isPath)
            ForEach(Array(sketch.openings.enumerated()),id: \.offset) { index, opening in
                HStack {
                    Text("Hueco \(index+1)").bold()
                    Spacer()
                    Button("Eliminar",systemImage: "trash") {
                        change { $0.openings.remove(at:index) }
                    }.labelStyle(.iconOnly)
                }
                ForEach(0..<3, id: \.self) { axis in
                    LabeledContent(["Centro U","Centro V","Radio (mm)"][axis]) {
                        TextField("Hueco", value: Binding(get: { opening[axis] }, set: { value in
                            guard sketch.openings.indices.contains(index) else { return }
                            change { $0.openings[index][axis] = value }
                        }), format: .number).labelsHidden()
                    }
                }
            }
            Text(sketch.isPath ? "Traza el recorrido del barrido desde P1 hasta el último punto." : "Cada clic añade un vértice. Arrastra un punto para moverlo. La línea discontinua indica el cierre automático.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func coordinate(_ i: Int, axis: Int) -> Binding<Double> {
        Binding(get: { sketch.vertices.indices.contains(i) ? sketch.vertices[i].position[axis] : 0 }, set: { value in
            guard sketch.vertices.indices.contains(i) else { return }
            var point = sketch.vertices[i].position
            point[axis] = value
            change { try $0.move(i, to: point) }
        })
    }

    @ViewBuilder private func controls(_ i: Int) -> some View {
        let vertex = sketch.vertices[i]
        Picker("Punto", selection: $selected) {
            ForEach(sketch.vertices.indices, id: \.self) { Text("P\($0 + 1)").tag($0) }
        }
        Toggle("Fijar punto",isOn:Binding(get:{ vertex.fixed == true },set:{ enabled in
            change { $0.vertices[i].fixed = enabled ? true : nil }
        }))
        LabeledContent("U (mm)") { TextField("U", value: coordinate(i, axis: 0), format: .number).labelsHidden() }
        LabeledContent("V (mm)") { TextField("V", value: coordinate(i, axis: 1), format: .number).labelsHidden() }
        if (!sketch.isPath && sketch.vertices.count >= 3) || i + 1 < sketch.vertices.count {
            Divider()
            Text("P\(i + 1) → P\(sketch.next(i) + 1)").font(.headline)
            let mm = length(sketch.vector(i))
            Picker("Regla", selection: Binding(get: { vertex.rule }, set: { rule in
                change { try $0.setSegment(i, rule: rule, length: mm) }
            })) {
                ForEach(SegmentRule.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if vertex.rule.usesReference {
                Picker("Referencia", selection: Binding(get: { vertex.reference ?? -1 }, set: { ref in
                    change { $0.vertices[i].reference = ref }
                })) {
                    ForEach(sketch.vertices.indices.filter { $0 != i && (!sketch.isPath || $0 < sketch.vertices.count-1) }, id: \.self) { j in
                        Text("P\(j+1) → P\(sketch.next(j)+1)").tag(j)
                    }
                }
            } else if vertex.rule == .tangent {
                Text("Continúa la tangente del segmento anterior.").font(.caption)
            }
            LabeledContent("Cuerda (mm)") {
                TextField("Longitud", value: Binding(get: { mm }, set: { value in
                    guard sketch.vertices.indices.contains(i) else { return }
                    change { try $0.setSegment(i, rule: vertex.rule, length: value) }
                }), format: .number).labelsHidden().disabled(vertex.rule == .equal)
            }
            Toggle("Fijar longitud",isOn:Binding(get:{ vertex.lockedLength != nil },set:{ enabled in
                change { $0.vertices[i].lockedLength = enabled ? mm : nil }
            })).disabled(vertex.rule == .equal)
            let vector = sketch.vector(i)
            LabeledContent("Dirección (°)") {
                TextField("Dirección", value: Binding(get: { atan2(vector.y,vector.x) * 180 / .pi }, set: { value in
                    guard sketch.vertices.indices.contains(i) else { return }
                    change { try $0.orient(i,degrees: value) }
                }), format: .number).labelsHidden()
            }
            LabeledContent("Arco (°)") {
                TextField("Ángulo", value: Binding(get: { vertex.arcDegrees ?? 0 }, set: { value in
                    guard sketch.vertices.indices.contains(i) else { return }
                    guard (-180...180).contains(value) else { warning = "Usa entre −180° y 180°."; return }
                    change { $0.vertices[i].arcDegrees = value == 0 ? nil : value }
                }), format: .number).labelsHidden()
            }
            Text("0° traza una recta. Cambia el signo para invertir el arco.").font(.caption)
            if vertex.rule == .rigid {
                Text("Al arrastrar se conservan longitud y dirección.").font(.caption).foregroundStyle(.secondary)
            }
        }
        if sketch.vertices.count >= 3 {
            LabeledContent("Recorte (mm)") {
                TextField("Distancia",value: $trimDistance, format: .number).labelsHidden()
            }
            HStack {
                Button("Recortar") { change { try $0.trimCorner(i,distance: trimDistance) } }
                    .help("Recorta ambos lados de este vértice y los une con una recta.")
                Button("Extender") {
                    change { try $0.extendCorner(i) }
                    selected = min(i,sketch.vertices.count-1)
                }.help("Prolonga los lados vecinos hasta sustituir este segmento por su intersección.")
            }
        }
        Button("Eliminar punto", systemImage: "trash") {
            change { profile in
                let previous = (i + profile.vertices.count - 1) % profile.vertices.count
                profile.vertices[previous].lockedLength = nil
                profile.vertices[previous].reference = nil
                profile.vertices[previous].rule = .free
                profile.vertices[previous].arcDegrees = nil
                profile.vertices.remove(at: i)
                profile.repairReferences(afterRemoving: i)
            }
            selected = max(0, i - 1)
        }
    }

    private var drawing: some View {
        GeometryReader { proxy in
            let grid = SketchGrid(size: proxy.size, u: 0, v: 0, width: span, height: span)
            let step = SketchGrid.readableStep(for: 16 / grid.scale)
            let points = sketch.vertices.map { grid.point(u: $0.position.x, v: $0.position.y) }
            Canvas { context, size in
                var background = Path()
                for i in stride(from: 0, to: triangles.count, by: 3) {
                    background.addLines(triangles[i..<(i+3)].map { grid.point(u: $0.x,v: $0.y) })
                    background.closeSubpath()
                }
                context.fill(background, with: .color(.secondary.opacity(0.28)))
                grid.draw(in: &context, size: size, step: step)
                render(&context, points)
                for opening in sketch.openings where (0.001...10000).contains(opening.z) &&
                   abs(opening.x) <= 10000 && abs(opening.y) <= 10000 {
                    let center = grid.point(u: opening.x,v: opening.y)
                    let r = opening.z * grid.scale
                    let hole = Path(ellipseIn: CGRect(x: center.x-r,y: center.y-r,width: 2*r,height: 2*r))
                    context.stroke(hole, with: .color(.orange), lineWidth: 2)
                    if constraining {
                        context.fill(Path(ellipseIn: CGRect(x: center.x-4,y: center.y-4,width: 8,height: 8)), with: .color(.orange))
                    }
                }
                if constraining { highlight(&context, grid) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if dragging == nil {
                    endDrag()
                    released = false
                    dragging = points.indices.first { hypot(points[$0].x - drag.startLocation.x,
                                                           points[$0].y - drag.startLocation.y) < 10 } ?? -1
                    if let i = dragging, i >= 0 {
                        selected = i
                        dragStart = sketch
                    }
                }
                guard let i = dragging, i >= 0, drag.translation != .zero,
                      !constraining || hypot(drag.translation.width, drag.translation.height) >= 4 else { return }
                let (u,v) = grid.position(at: drag.location, step: snap ? step : 0)
                dragTarget = (i, SIMD2(u,v))
                solveDrag()
            }.onEnded { drag in
                defer { dragging = nil }
                released = true
                if !solving && dragTarget == nil { endDrag() }
                if constraining {
                    let (u,v) = grid.position(at: drag.location, step: 0)
                    guard hypot(drag.translation.width, drag.translation.height) < 4,
                          let pick = sketch.pick(near: SIMD2(u,v), tolerance: 9 / grid.scale) else { return }
                    if let at = picks.firstIndex(of: pick) { picks.remove(at: at) } else { picks.append(pick) }
                    return
                }
                guard dragging == -1 else { return }
                guard points.count < 128 else { warning = "Máximo de 128 vértices."; return }
                let (u,v) = grid.position(at: drag.location, step: snap ? step : 0)
                change { profile in
                    if let last = profile.vertices.indices.last {
                        profile.vertices[last].lockedLength = nil
                        profile.vertices[last].reference = nil
                        profile.vertices[last].rule = .free
                        profile.vertices[last].arcDegrees = nil
                    }
                    profile.vertices.append(SketchVertex(position: SIMD2(u,v)))
                    profile.pruneConstraints()
                }
                selected = sketch.vertices.count - 1
            })
            .overlay(alignment: .bottomLeading) {
                Text("\(sketch.planeName)   ·   \(step.formatted()) mm").font(.caption.monospacedDigit())
                    .padding(6).background(.regularMaterial).allowsHitTesting(false)
            }
            .accessibilityLabel("Perfil en \(sketch.planeName), \(points.count) vértices. \(SketchStatus(diagnosis, discarded: rejected != nil).text)")
        }.background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).clipped()
    }

    private func highlight(_ context: inout GraphicsContext, _ grid: SketchGrid) {
        func point(_ p: SIMD2<Double>) -> CGPoint { grid.point(u: p.x, v: p.y) }
        for pick in picks {
            var path = Path()
            if pick.element == .point, let p = sketch.position(pick.id) {
                path.addEllipse(in: CGRect(x: point(p).x-9, y: point(p).y-9, width: 18, height: 18))
            } else if let h = sketch.openingIDs?.firstIndex(of: pick.id), sketch.openings.indices.contains(h) {
                let hole = sketch.openings[h], c = point([hole.x, hole.y]), r = hole.z * grid.scale
                path.addEllipse(in: CGRect(x: c.x-r, y: c.y-r, width: 2*r, height: 2*r))
            } else if let i = sketch.vertices.firstIndex(where: { $0.id == pick.id }) {
                path.move(to: point(sketch.vertices[i].position))
                if let arc = sketch.arc(on: i) {
                    let c = point(arc.center), from = sketch.vertices[i].position - arc.center
                    path.addRelativeArc(center: c, radius: arc.radius * grid.scale,
                                        startAngle: .radians(-atan2(from.y, from.x)), delta: .radians(-arc.sweep))
                } else { path.addLine(to: point(sketch.vertices[sketch.next(i)].position)) }
            }
            context.stroke(path, with: .color(.pink), lineWidth: 5)
        }
    }

    private func render(_ context: inout GraphicsContext, _ points: [CGPoint]) {
        func segment(_ i: Int, _ path: inout Path) {
            let a = points[i], b = points[sketch.next(i)]
            let angle = (sketch.vertices[i].arcDegrees ?? 0) * .pi / 180
            guard abs(angle) > 1e-10 else { path.addLine(to: b); return }
            let factor = 0.5 / tan(angle/2)
            let center = CGPoint(x: (a.x+b.x)/2 + (b.y-a.y)*factor,
                                 y: (a.y+b.y)/2 - (b.x-a.x)*factor)
            path.addRelativeArc(center: center, radius: hypot(a.x-center.x,a.y-center.y),
                                startAngle: .radians(atan2(a.y-center.y,a.x-center.x)), delta: .radians(-angle))
        }
        if !sketch.isPath && points.count >= 3 {
            var fill = Path()
            fill.move(to: points[0])
            for i in points.indices { segment(i,&fill) }
            fill.closeSubpath()
            context.fill(fill, with: .color(.accentColor.opacity(0.13)))
        }
        for i in points.indices {
            let a = points[i], b = points[sketch.next(i)]
            let active = i == selected
            if i + 1 < points.count || (!sketch.isPath && points.count >= 3) {
                var line = Path()
                line.move(to: a)
                segment(i,&line)
                context.stroke(line, with: .color(active ? .orange : .accentColor),
                               style: StrokeStyle(lineWidth: active ? 3 : 2, dash: i == points.count-1 ? [6,4] : []))
                if dimensions && hypot(a.x-b.x, a.y-b.y) > 40 {
                    let value = length(sketch.vector(i)).formatted(.number.precision(.fractionLength(0...2)))
                    let prefix = sketch.vertices[i].rule == .free ? "" : String(sketch.vertices[i].rule.rawValue.prefix(1)) + " "
                    let steep = abs(a.y-b.y) > abs(a.x-b.x)
                    let bulge = tan((sketch.vertices[i].arcDegrees ?? 0) * .pi / 720)
                    let dx = -(b.y-a.y) * bulge / 2
                    let dy = (b.x-a.x) * bulge / 2
                    let at = CGPoint(x: (a.x+b.x)/2 + dx + (steep ? (dx < 0 ? -30 : 30) : 0),
                                     y: (a.y+b.y)/2 + dy + (steep ? 0 : (dy > 0 ? 12 : -12)))
                    context.draw(Text((sketch.vertices[i].lockedLength == nil ? "" : "= ") + prefix + value).font(.caption.monospacedDigit()), at: at)
                }
            }
            let dot = Path(ellipseIn: CGRect(x: a.x-5, y: a.y-5, width: 10, height: 10))
            context.fill(dot, with: .color(sketch.vertices[i].fixed == true ? .red : active ? .orange : .accentColor))
            context.draw(Text("P\(i+1)").font(.caption2.bold()), at: CGPoint(x: a.x+12, y: a.y+12))
        }
    }
}
