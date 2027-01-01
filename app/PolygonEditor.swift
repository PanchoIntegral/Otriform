import SwiftUI
import simd

private enum Panel { case draw, constrain, project }

private enum DrawTool: String, CaseIterable {
    case vertex = "Añadir vértices", contour = "Nuevo contorno", point = "Punto auxiliar"
    case line = "Línea o eje auxiliar", circle = "Círculo auxiliar", spline = "Spline"
}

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
    @State private var panel = Panel.draw
    @State private var preview: PolygonSketch?
    @State private var replacing: UUID?
    @State private var problems: [UUID: StepStop] = [:]
    @State private var problemTicket = 0
    @State private var picks: [SketchPick] = []
    /// Where the dragged point is asked to go next, while another position is being solved.
    @State private var dragTarget: (vertex: Int, point: Int?, to: SIMD2<Double>)?
    /// The spline point being dragged; `vertex` is its side.
    @State private var draggingPoint: (vertex: Int, point: Int)?
    /// The points of the spline being drawn.
    @State private var draft: [SIMD2<Double>] = []
    @State private var closedSpline = false
    @State private var interpolated = true
    @State private var controlPolygon = false
    @State private var comb = false
    @State private var solving = false
    @State private var released = true
    @State private var edition = 0
    @State private var tool = DrawTool.vertex
    /// The first end of the auxiliary line being drawn.
    @State private var lineStart: SIMD2<Double>?
    @State private var newU = 0.0
    @State private var newV = 0.0
    @State private var radius = 5.0

    init(store: Workspace, feature: Feature, profile: PolygonSketch, triangles: [SIMD2<Double>] = []) {
        self.triangles = triangles
        self.store = store
        self.feature = feature
        var profile = profile
        profile.identify(in: feature.id) // Constraints need every point and opening named.
        _sketch = State(initialValue: profile)
        _span = State(initialValue: Self.extent(profile, triangles))
        // A stopped sketch with projections opens where they are repaired.
        if store.stops[feature.id] != nil && profile.projections != nil { _panel = State(initialValue: .project) }
    }

    private var constraining: Bool { panel == .constrain }

    private func checkReferences() {
        problemTicket += 1
        let ticket = problemTicket, subject = sketch, project = store.project
        guard subject.projections != nil else { problems = [:]; return }
        Kernel.queue.async {
            let result = Result { try project.projectionProblems(subject) }
            DispatchQueue.main.async {
                guard ticket == problemTicket else { return }
                switch result {
                case .success(let found):
                    problems = found
                    if !found.isEmpty { AccessibilityNotification.Announcement("\(found.count) referencias por reparar.").post() }
                case .failure(let error): warning = error.localizedDescription
                }
            }
        }
    }

    private static func extent(_ profile: PolygonSketch, _ triangles: [SIMD2<Double>]) -> Double {
        let radius = (profile.vertices.map(\.position) + profile.vertices.flatMap { $0.spline?.points ?? [] } + triangles).map { max(abs($0.x), abs($0.y)) }.max() ?? 60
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
                if let k = goal.point { try next.moveSplinePoint(goal.vertex, k, to: goal.to) }
                else { try next.move(goal.vertex, to: goal.to) }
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
            if sketch.vertices.isEmpty && sketch.openings.isEmpty {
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
            if sketch.projections != nil {
                Label("Referencia vinculada", systemImage: "link").font(.callout).foregroundStyle(.purple)
            }
            if !problems.isEmpty {
                Button(problems.count == 1 ? "Reparar 1 referencia" : "Reparar \(problems.count) referencias",
                       systemImage: "exclamationmark.triangle.fill") { panel = .project }.foregroundStyle(.red)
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
                    Picker("Panel", selection: $panel) {
                        Text("Dibujar").tag(Panel.draw)
                        Text("Restringir").tag(Panel.constrain)
                        Text("Proyectar").tag(Panel.project)
                    }.pickerStyle(.segmented).labelsHidden()
                    ScrollView {
                        if constraining {
                            ConstraintPanel(sketch: sketch, shown: rejected ?? sketch, diagnosis: diagnosis,
                                            formulas: feature.formulas ?? [:], picks: $picks) { change($0) }
                        } else if panel == .project {
                            ProjectionPanel(store: store, feature: feature.id, sketch: sketch, problems: problems,
                                            preview: $preview, replacing: $replacing) { change($0) }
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
                        lineStart = nil
                        draft = []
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
                }.buttonStyle(.borderedProminent).disabled(solving || !complete || !draft.isEmpty)
            }
        }
        .padding(20).frame(minWidth: 810, idealWidth: 940, minHeight: 530, idealHeight: 620)
        .disabled(store.busy).interactiveDismissDisabled()
        .onChange(of: rejected ?? sketch, initial: true) { _, subject in diagnose(subject) }
        .onChange(of: sketch) { _, next in
            let existing = Set(next.pickable)
            picks.removeAll { !existing.contains($0) }
        }
        .onChange(of: tool) { _, _ in (lineStart, draft) = (nil, []) }
        .onChange(of: panel) { _, _ in (lineStart, draft) = (nil, []) }
        .onChange(of: sketch.projections, initial: true) { _, _ in checkReferences() }
        // What is about to be projected has to be in view.
        .onChange(of: preview) { _, next in if let next { span = max(span, Self.extent(next, triangles)) } }
    }

    private var complete: Bool {
        let solid = sketch.contours.filter { sketch.vertices[$0.lowerBound].construction != true }
        if sketch.isPath { return solid.first.map { $0.count >= 2 } ?? false }
        return solid.allSatisfy { $0.count >= 3 || $0.contains { sketch.vertices[$0].spline != nil } } && (!solid.isEmpty || !sketch.bores.isEmpty)
    }

    /// The contour that new vertices go to: the one of the chosen point, unless it is auxiliary.
    private var target: UUID {
        guard sketch.vertices.indices.contains(selected), sketch.vertices[selected].construction != true
        else { return sketch.mainID }
        return sketch.contourID(selected)
    }

    private var targetName: String {
        sketch.contours.first { sketch.contourID($0.lowerBound) == target }.map(sketch.contourName)
            ?? (sketch.isPath ? "Trayectoria" : "Contorno principal")
    }

    /// What a click on the drawing does, also reachable by typing the coordinates.
    private func place(_ p: SIMD2<Double>) {
        guard abs(p.x) <= 10000, abs(p.y) <= 10000 else { warning = "Coordenadas fuera de rango."; return }
        if tool == .line && lineStart == nil { lineStart = p; return }
        if tool == .spline {
            guard draft.count < PolygonSketch.maxSplinePoints else { warning = "Demasiados puntos en la spline."; return }
            guard draft.last.map({ length($0 - p) >= 0.001 }) ?? true else { warning = "Separa los puntos coincidentes de la spline."; return }
            draft.append(p)
            warning = nil
            return
        }
        let old = Set(sketch.vertices.map(\.id)), target = target
        change {
            switch tool {
            case .vertex:
                guard $0.vertices.count < 128 else { throw CADFailure.message("Máximo de 128 vértices.") }
                // The new point would split the closing side, and a spline there would be lost.
                if let last = $0.vertices.indices.last(where: { i in sketch.contourID(i) == target }), $0.hasSide(last), $0.vertices[last].spline != nil {
                    throw CADFailure.message("El lado de cierre es una spline. Inserta puntos en ella o conviértela en recta.")
                }
                $0.appendVertex(p, to: target)
            case .contour: try $0.addContour([p])
            case .point: try $0.addPoint(p)
            case .line: try $0.addLine(lineStart ?? p, p)
            case .circle: try $0.addCircle(p, radius: radius, construction: true)
            case .spline: break // Collected above until it is finished.
            }
        }
        guard warning == nil else { return }
        lineStart = nil
        if let new = sketch.vertices.firstIndex(where: { !old.contains($0.id) }) {
            selected = new
            if tool == .contour { tool = .vertex }
        }
    }

    private func finishSpline() {
        var made: UUID?
        change { made = try $0.drawSpline(draft, closed: closedSpline, interpolated: interpolated) }
        guard warning == nil, let made else { return }
        draft = []
        selected = sketch.vertices.firstIndex { $0.id == made } ?? selected
        tool = .vertex
    }

    @ViewBuilder private var splineTool: some View {
        Picker("Forma", selection: $interpolated) {
            Text("Por puntos de paso").tag(true)
            Text("Por puntos de control").tag(false)
        }
        Toggle("Cerrada", isOn: $closedSpline).disabled(sketch.isPath)
        Text(sketch.isPath ? "Continúa la trayectoria desde su último punto."
             : closedSpline ? "Crea un contorno." : "Abierta crea una curva auxiliar. Para que forme parte de un contorno, convierte uno de sus lados.")
            .font(.caption).foregroundStyle(.secondary)
        ForEach(Array(draft.enumerated()), id: \.offset) { k, p in
            HStack {
                Text("\(k+1): U \(p.x.formatted()) · V \(p.y.formatted())").font(.callout)
                Spacer()
                Button("Quitar punto \(k+1) de la spline nueva", systemImage: "trash") { draft.remove(at: k) }.labelStyle(.iconOnly)
            }
        }
        HStack {
            Button("Terminar spline") { finishSpline() }.keyboardShortcut(.return, modifiers: .command).disabled(draft.count < 3)
                .help("Con 3 puntos o más. ⌘↩")
            Button("Descartar") { draft = [] }.disabled(draft.isEmpty)
        }
    }

    /// Converting and deleting reorder the vertices: the chosen point stays chosen.
    private func keepingSelection(_ update: (inout PolygonSketch) throws -> Void) {
        let id = sketch.vertices.indices.contains(selected) ? sketch.vertices[selected].id : nil
        change(update)
        selected = sketch.vertices.firstIndex { $0.id == id } ?? max(0, min(selected, sketch.vertices.count - 1))
    }

    private var geometry: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Herramienta", selection: $tool) {
                ForEach(DrawTool.allCases.filter { !sketch.isPath || $0 != .contour }, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if tool == .spline { splineTool }
            if tool == .vertex { Text("Se añaden a: \(targetName)").font(.caption) }
            if tool == .circle {
                LabeledContent("Radio (mm)") { TextField("Radio del círculo nuevo", value: $radius, format: .number).labelsHidden() }
            }
            HStack {
                TextField("U del nuevo punto", value: $newU, format: .number)
                TextField("V del nuevo punto", value: $newV, format: .number)
                Button(tool == .line ? (lineStart == nil ? "Inicio" : "Fin") : "Añadir") { place(SIMD2(newU, newV)) }
                    .accessibilityLabel(tool.rawValue + (tool == .line ? (lineStart == nil ? ", primer extremo" : ", segundo extremo") : "")
                                        + " en las coordenadas escritas")
            }.labelsHidden()
            if sketch.isPath {
                ForEach(sketch.sharpCurveCorners, id: \.to) { corner in
                    Text("La esquina en P\(corner.to+1), junto a una curva, puede impedir el barrido.").font(.callout)
                    Button("Suavizar P\(corner.to+1) (G1)") { change { try $0.smoothCorner(corner.from, corner.to) } }
                        .help("Añade continuidad tangente: las dos curvas llegan con la misma dirección.")
                }
            }
            if sketch.hasSplines {
                Toggle("Polígono de control", isOn: $controlPolygon)
                Toggle("Peine de curvatura", isOn: $comb)
                Text("Arrastra los puntos de una spline; junto a un extremo cambian su tangente. ⌥ + clic en la curva inserta un punto.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Text("Vértices · \(sketch.vertices.count)").font(.headline)
            if sketch.vertices.indices.contains(selected) {
                controls(selected).id(selected)
            } else {
                Text("Haz clic en la cuadrícula para colocar el primer punto.").foregroundStyle(.secondary)
            }
            if !sketch.contours.isEmpty {
                Divider()
                Text("Contornos").font(.headline)
                ForEach(sketch.contours, id: \.lowerBound) { contourRow($0) }
            }
            Divider()
            Button("Añadir hueco",systemImage: "plus.circle") {
                change { $0.openings.append([0,0,2]) }
            }.disabled(sketch.openings.count >= 32 || sketch.isPath)
            ForEach(Array(sketch.openings.enumerated()),id: \.offset) { index, opening in
                HStack {
                    Text(sketch.circleName(index)).bold()
                    Spacer()
                    Button("Eliminar \(sketch.circleName(index))",systemImage: "trash") {
                        change { $0.removeOpening(index) }
                    }.labelStyle(.iconOnly).disabled(sketch.isLinked(circle: index))
                }
                if sketch.isLinked(circle: index) {
                    Label("Referencia vinculada · solo lectura", systemImage: "link").font(.caption).foregroundStyle(.purple)
                    Text("Centro \(opening.x.formatted()), \(opening.y.formatted()) · radio \(opening.z.formatted()) mm").font(.callout)
                } else {
                Toggle("Auxiliar", isOn: Binding(get: { sketch.isAuxiliaryCircle(index) }, set: { on in
                    guard let ids = sketch.openingIDs, ids.indices.contains(index) else { return }
                    change { try $0.setConstruction(ids[index], on) }
                })).accessibilityLabel("\(sketch.circleName(index)) como geometría auxiliar")
                ForEach(0..<3, id: \.self) { axis in
                    LabeledContent(["Centro U","Centro V","Radio (mm)"][axis]) {
                        TextField("\(["Centro U","Centro V","Radio"][axis]) de \(sketch.circleName(index))", value: Binding(get: { opening[axis] }, set: { value in
                            guard sketch.openings.indices.contains(index) else { return }
                            change {
                                $0.openings[index][axis] = value
                                guard $0.openings[index][axis] == value else {
                                    throw CADFailure.message("El hueco \(index+1) está fijo. Quita Punto fijo para cambiarlo.")
                                }
                            }
                        }), format: .number).labelsHidden()
                    }
                }
                }
            }
            Text(sketch.isPath ? "Traza el recorrido del barrido desde P1 hasta el último punto." : "Haz clic o escribe las coordenadas. Arrastra un punto para moverlo. La línea de trazos es el cierre automático; la de trazo y punto, con «aux», es geometría auxiliar.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func contourRow(_ r: Range<Int>) -> some View {
        let id = sketch.contourID(r.lowerBound), name = sketch.contourName(r)
        let chosen = r.contains(selected)
        HStack {
            Button { selected = r.lowerBound } label: {
                Label(name, systemImage: chosen ? "checkmark.circle.fill" : "circle")
            }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
            Spacer()
            Button("Eliminar \(name)", systemImage: "trash") { keepingSelection { $0.removeContour(id) } }
                .labelStyle(.iconOnly).disabled(sketch.isProjected(vertex: r.lowerBound))
        }
        if !sketch.isProjected(vertex: r.lowerBound) && !(sketch.isPath && sketch.vertices[r.lowerBound].contour == nil) {
            Toggle("Auxiliar", isOn: Binding(get: { sketch.vertices.indices.contains(r.lowerBound) && sketch.vertices[r.lowerBound].construction == true },
                                             set: { on in keepingSelection { try $0.setConstruction(id, on) } }))
                .accessibilityLabel("\(name) como geometría auxiliar")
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
        Picker("Punto", selection: $selected) {
            ForEach(sketch.vertices.indices, id: \.self) {
                Text("P\($0 + 1)" + (sketch.isProjected(vertex: $0) ? " · vinculado" : sketch.vertices[$0].construction == true ? " · auxiliar" : "")).tag($0)
            }
        }
        if sketch.isProjected(vertex: i) {
            Label("Referencia vinculada · solo lectura", systemImage: "link").foregroundStyle(.purple)
            let at = sketch.vertices[i].position
            Text("U \(at.x.formatted()) · V \(at.y.formatted()) mm")
            Text("Para editarla, desvincúlala en Proyectar.").font(.caption).foregroundStyle(.secondary)
        } else {
            editableControls(i)
        }
    }

    @ViewBuilder private func editableControls(_ i: Int) -> some View {
        let vertex = sketch.vertices[i]
        Toggle("Fijar punto",isOn:Binding(get:{ vertex.fixed == true },set:{ enabled in
            change { $0.vertices[i].fixed = enabled ? true : nil }
        }))
        LabeledContent("U (mm)") { TextField("U", value: coordinate(i, axis: 0), format: .number).labelsHidden() }
        LabeledContent("V (mm)") { TextField("V", value: coordinate(i, axis: 1), format: .number).labelsHidden() }
        if sketch.hasSide(i) {
            Divider()
            Text("P\(i + 1) → P\(sketch.next(i) + 1)").font(.headline)
        }
        if vertex.spline != nil {
            SplineControls(sketch: sketch, side: i) { change($0) }
        } else if sketch.hasSide(i) {
            Menu("Convertir en spline") {
                Button("Por puntos de paso") { change { try $0.makeSpline(i) } }
                Button("Por puntos de control") { change { try $0.makeSpline(i, interpolated: false) } }
            }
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
                    ForEach(sketch.sides.filter { $0 != i && sketch.vertices[$0].spline == nil }, id: \.self) { j in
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
        if sketch.contourRange(i).count >= 3 {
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
            change { $0.removeVertex(i) }
            selected = max(0, i - 1)
        }
        .disabled(!sketch.canRemoveVertex(i))
        .help(sketch.canRemoveVertex(i) ? "Elimina el punto y une sus dos lados."
                                        : "El contorno quedaría sin área. Añade puntos a la spline o elimina el contorno.")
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
                render(&context, points, grid)
                for (h, opening) in sketch.openings.enumerated() where (0.001...10000).contains(opening.z) &&
                   abs(opening.x) <= 10000 && abs(opening.y) <= 10000 {
                    let center = grid.point(u: opening.x,v: opening.y)
                    let r = opening.z * grid.scale
                    let hole = Path(ellipseIn: CGRect(x: center.x-r,y: center.y-r,width: 2*r,height: 2*r))
                    let auxiliary = sketch.isAuxiliaryCircle(h)
                    let id = sketch.openingIDs.flatMap { $0.indices.contains(h) ? $0[h] : nil }
                    let reference = sketch.isLinked(circle: h) ? id : nil
                    let color: Color = reference.map(referenceColor) ?? (auxiliary ? .secondary : .orange)
                    context.stroke(hole, with: .color(color),
                                   style: StrokeStyle(lineWidth: 2, dash: auxiliary ? Self.auxiliaryDash : []))
                    if auxiliary {
                        let mark = reference.map { referenceMark($0) } ?? Text("aux \(h+1)")
                        context.draw(mark.font(.caption2.bold()), at: CGPoint(x: center.x, y: center.y-r-8))
                    }
                    if constraining {
                        context.fill(Path(ellipseIn: CGRect(x: center.x-4,y: center.y-4,width: 8,height: 8)), with: .color(auxiliary ? .secondary : .orange))
                    }
                }
                if panel == .project { drawPreview(&context, grid) }
                if constraining { highlight(&context, grid) }
                drawSplines(&context, grid)
                if let lineStart {
                    let at = grid.point(u: lineStart.x, v: lineStart.y)
                    context.draw(Text("+ inicio").font(.caption.bold()), at: at, anchor: .leading)
                }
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
                    } else if panel != .project, tool != .spline || constraining,
                              let hit = splinePoint(near: drag.startLocation, grid) {
                        selected = hit.vertex
                        draggingPoint = hit
                        dragStart = sketch
                    }
                }
                if let hit = draggingPoint {
                    guard drag.translation != .zero, hypot(drag.translation.width, drag.translation.height) >= (constraining ? 4 : 1) else { return }
                    let (u,v) = grid.position(at: drag.location, step: snap ? step : 0)
                    dragTarget = (hit.vertex, hit.point, SIMD2(u,v))
                    solveDrag()
                    return
                }
                guard let i = dragging, i >= 0, !sketch.isProjected(vertex: i), drag.translation != .zero,
                      !constraining || hypot(drag.translation.width, drag.translation.height) >= 4 else { return }
                let (u,v) = grid.position(at: drag.location, step: snap ? step : 0)
                dragTarget = (i, nil, SIMD2(u,v))
                solveDrag()
            }.onEnded { drag in
                defer { dragging = nil; draggingPoint = nil }
                released = true
                if !solving && dragTarget == nil { endDrag() }
                if constraining {
                    let (u,v) = grid.position(at: drag.location, step: 0)
                    guard hypot(drag.translation.width, drag.translation.height) < 4,
                          let pick = sketch.pick(near: SIMD2(u,v), tolerance: 9 / grid.scale) else { return }
                    if let at = picks.firstIndex(of: pick) { picks.remove(at: at) } else { picks.append(pick) }
                    return
                }
                guard panel == .draw else { return }
                // A spline may start or end at an existing point, which need not be on the grid.
                if tool == .spline, let i = dragging, i >= 0, sketch.vertices.indices.contains(i) { place(sketch.vertices[i].position); return }
                guard dragging == -1, draggingPoint == nil else { return }
                let (x,y) = grid.position(at: drag.location, step: 0)
                if tool != .spline, let i = sketch.spline(near: SIMD2(x,y), tolerance: 6 / grid.scale) {
                    selected = i
                    if NSEvent.modifierFlags.contains(.option) { change { try $0.insertSplinePoint(i, at: SIMD2(x,y)) } }
                    return
                }
                let (u,v) = grid.position(at: drag.location, step: snap ? step : 0)
                place(SIMD2(u,v))
            })
            .overlay(alignment: .bottomLeading) {
                Text("\(sketch.planeName)   ·   \(step.formatted()) mm").font(.caption.monospacedDigit())
                    .padding(6).background(.regularMaterial).allowsHitTesting(false)
            }
            .accessibilityLabel("Perfil en \(sketch.planeName), \(sketch.contours.count) contornos, \(points.count) vértices, \(sketch.vertices.count { $0.spline != nil }) splines, \(sketch.openings.count) círculos. \(SketchStatus(diagnosis, discarded: rejected != nil).text)")
        }.background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).clipped()
    }

    private func splinePoint(near location: CGPoint, _ grid: SketchGrid) -> (vertex: Int, point: Int)? {
        for i in sketch.vertices.indices {
            for (k, p) in (sketch.vertices[i].spline?.points ?? []).enumerated() {
                let at = grid.point(u: p.x, v: p.y)
                if hypot(at.x - location.x, at.y - location.y) < 9 { return (i, k) }
            }
        }
        return nil
    }

    /// Control polygon, comb, points and tangent handles of the splines, and the one being drawn.
    private func drawSplines(_ context: inout GraphicsContext, _ grid: SketchGrid) {
        func point(_ p: SIMD2<Double>) -> CGPoint { grid.point(u: p.x, v: p.y) }
        func line(_ list: [SIMD2<Double>]) -> Path { var path = Path(); path.addLines(list.map(point)); return path }
        if comb {
            for teeth in sketch.combs(size: 40 / grid.scale) {
                for tooth in teeth { context.stroke(line([tooth.on, tooth.tip]), with: .color(.teal.opacity(0.5))) }
                context.stroke(line(teeth.map(\.tip)), with: .color(.teal), lineWidth: 1.5)
            }
        }
        if panel != .project {
            for i in sketch.vertices.indices {
                guard let spline = sketch.vertices[i].spline else { continue }
                if controlPolygon, let curve = sketch.curve(side: i) {
                    context.stroke(line(curve.poles), with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                if i == selected {
                    let ends = [sketch.vertices[i].position, sketch.vertices[sketch.next(i)].position]
                    for (end, neighbor) in zip(ends, [spline.points.first, spline.points.last]) {
                        if let neighbor { context.stroke(line([end, neighbor]), with: .color(.orange), lineWidth: 1.5) }
                    }
                }
                for p in spline.points {
                    let at = point(p), box = CGRect(x: at.x-4, y: at.y-4, width: 8, height: 8)
                    // Squares are control points; circles, points the curve goes through.
                    context.fill(spline.interpolated ? Path(ellipseIn: box) : Path(box), with: .color(i == selected ? .orange : .accentColor))
                }
            }
        }
        if let first = draft.first {
            let through = closedSpline && draft.count > 2 ? draft + [first] : draft
            if through.count > 1 {
                let curve = SplineCurve(through, interpolated: interpolated)
                context.stroke(line((0...128).map { curve.evaluate(Double($0) / 128).position }), with: .color(.orange), lineWidth: 2)
                if !interpolated { context.stroke(line(through), with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            }
            for (k, p) in draft.enumerated() {
                context.draw(Text("\(Image(systemName: "circle.fill")) \(k+1)").font(.caption2.bold()), at: point(p))
            }
        }
    }

    private static let auxiliaryDash: [CGFloat] = [10, 4, 2, 4]

    private func broken(_ entity: UUID) -> Bool {
        sketch.projections?.contains { problems[$0.id] != nil && $0.entities.contains(entity) } == true
    }

    private func referenceColor(_ entity: UUID) -> Color { broken(entity) ? .red : .purple }

    private func referenceMark(_ entity: UUID) -> Text {
        Text("\(Image(systemName: broken(entity) ? "exclamationmark.triangle" : "link")) \(broken(entity) ? "perdida" : "ref")")
    }

    private func drawPreview(_ context: inout GraphicsContext, _ grid: SketchGrid) {
        guard let preview else { return }
        let entry = replacing == nil ? preview.projections?.last : preview.projections?.first { $0.id == replacing }
        var path = Path()
        for id in entry?.entities ?? [] {
            if let h = preview.openingIDs?.firstIndex(of: id) {
                let hole = preview.openings[h], c = grid.point(u: hole.x, v: hole.y), r = hole.z * grid.scale
                path.addEllipse(in: CGRect(x: c.x-r, y: c.y-r, width: 2*r, height: 2*r))
                continue
            }
            for i in preview.vertices.indices where preview.vertices[i].contour == id && preview.hasSide(i) {
                let a = preview.vertices[i].position, b = preview.vertices[preview.next(i)].position
                path.move(to: grid.point(u: a.x, v: a.y))
                if let arc = preview.arc(on: i) {
                    let from = a - arc.center
                    path.addRelativeArc(center: grid.point(u: arc.center.x, v: arc.center.y), radius: arc.radius * grid.scale,
                                        startAngle: .radians(-atan2(from.y, from.x)), delta: .radians(-arc.sweep))
                } else { path.addLine(to: grid.point(u: b.x, v: b.y)) }
            }
        }
        context.stroke(path, with: .color(.purple), style: StrokeStyle(lineWidth: 4, dash: [5, 3]))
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
                if sketch.vertices[i].spline != nil {
                    for p in sketch.samples(side: i).dropFirst() { path.addLine(to: point(p)) }
                } else if let arc = sketch.arc(on: i) {
                    let c = point(arc.center), from = sketch.vertices[i].position - arc.center
                    path.addRelativeArc(center: c, radius: arc.radius * grid.scale,
                                        startAngle: .radians(-atan2(from.y, from.x)), delta: .radians(-arc.sweep))
                } else { path.addLine(to: point(sketch.vertices[sketch.next(i)].position)) }
            }
            context.stroke(path, with: .color(.pink), lineWidth: 5)
        }
    }

    private func render(_ context: inout GraphicsContext, _ points: [CGPoint], _ grid: SketchGrid) {
        func segment(_ i: Int, _ path: inout Path) {
            if let spline = sketch.vertices[i].spline {
                for p in sketch.samples(side: i, count: max(64, 8 * (spline.points.count + 1))).dropFirst() {
                    path.addLine(to: grid.point(u: p.x, v: p.y))
                }
                return
            }
            let a = points[i], b = points[sketch.next(i)]
            let angle = (sketch.vertices[i].arcDegrees ?? 0) * .pi / 180
            guard abs(angle) > 1e-10 else { path.addLine(to: b); return }
            let factor = 0.5 / tan(angle/2)
            let center = CGPoint(x: (a.x+b.x)/2 + (b.y-a.y)*factor,
                                 y: (a.y+b.y)/2 - (b.x-a.x)*factor)
            path.addRelativeArc(center: center, radius: hypot(a.x-center.x,a.y-center.y),
                                startAngle: .radians(atan2(a.y-center.y,a.x-center.x)), delta: .radians(-angle))
        }
        var fill = Path()
        for r in sketch.contours where !sketch.isPath && (r.count >= 3 || r.contains { sketch.vertices[$0].spline != nil }) && sketch.vertices[r.lowerBound].construction != true {
            fill.move(to: points[r.lowerBound])
            for i in r { segment(i,&fill) }
            fill.closeSubpath()
        }
        context.fill(fill, with: .color(.accentColor.opacity(0.13)), style: FillStyle(eoFill: true))
        for i in points.indices {
            let a = points[i], b = points[sketch.next(i)]
            let active = i == selected
            let auxiliary = sketch.vertices[i].construction == true
            let reference = sketch.isProjected(vertex: i) ? sketch.vertices[i].contour : nil
            let color: Color = active ? .orange : reference.map(referenceColor) ?? (auxiliary ? .secondary : .accentColor)
            if sketch.hasSide(i) {
                var line = Path()
                line.move(to: a)
                segment(i,&line)
                let closing = i + 1 == sketch.contourRange(i).upperBound
                context.stroke(line, with: .color(color),
                               style: StrokeStyle(lineWidth: active ? 3 : 2, dash: auxiliary ? Self.auxiliaryDash : closing ? [6,4] : []))
                if auxiliary {
                    let mark = reference.map { referenceMark($0) } ?? Text("aux")
                    // A closed spline begins and ends at one point: its mark goes on the curve.
                    let on = sketch.vertices[i].spline == nil ? nil : sketch.evaluate(side: i, at: 0.5).position
                    context.draw(mark.font(.caption2.bold()), at: on.map { grid.point(u: $0.x, v: $0.y) }
                                 ?? CGPoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2))
                }
                if dimensions && !auxiliary && sketch.vertices[i].spline == nil && hypot(a.x-b.x, a.y-b.y) > 40 {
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
            context.fill(dot, with: .color(sketch.vertices[i].fixed == true ? .red : color))
            context.draw(Text("P\(i+1)" + (reference != nil ? " ref" : auxiliary ? " aux" : "")).font(.caption2.bold()), at: CGPoint(x: a.x+12, y: a.y+12))
        }
    }
}
