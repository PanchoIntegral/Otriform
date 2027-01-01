import simd
import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var project = Project()
    @Published private(set) var bodies: [Body] = []
    @Published private(set) var revision = 0
    @Published private(set) var meshRevision = 0
    @Published private(set) var busy = false
    @Published var issue: String?
    @Published private(set) var selectionIDs: [UUID] = []
    var selected: UUID? {
        get { selectionIDs.first }
        set { selectionIDs = newValue.map { [$0] } ?? []; face = nil; edge = nil }
    }

    func select(_ ids: Set<UUID>) {
        let visible = Set(bodies.map(\.id))
        if ids.count <= 1 { selected = ids.first; return }
        let retained = selectionIDs.filter { ids.contains($0) && visible.contains($0) }
        let added = bodies.map(\.id).filter { ids.contains($0) && !retained.contains($0) }
        selectionIDs = retained + added
        face = nil
        edge = nil
    }

    /// Bodies left out of the 3D view. They stay in the document, in exports and in checks.
    @Published private(set) var hidden: Set<UUID> = []

    func setHidden(_ ids: Set<UUID>, _ hide: Bool) {
        if hide {
            hidden.formUnion(ids.intersection(bodies.map(\.id)))
            if !hidden.isDisjoint(with: selectionIDs) { select(Set(selectionIDs).subtracting(hidden)) }
        } else { hidden.subtract(ids) }
    }

    func sides(of feature: Feature) async -> [DetailSide] {
        guard let selection = feature.operation.selection else { return [] }
        let project = self.project
        return await withCheckedContinuation { continuation in
            Kernel.queue.async { continuation.resume(returning: (try? Kernel.sides(of: selection, in: project)) ?? []) }
        }
    }

    /// Leaves only these bodies in view.
    func isolate(_ ids: Set<UUID>) {
        hidden = []
        setHidden(Set(bodies.map(\.id)).subtracting(ids), true)
    }

    /// Steps without a body because of a face or edge that is gone, and those that depend on them.
    @Published private(set) var stops: [UUID: StepStop] = [:]

    /// What to say before exporting, drawing or listing parts. Nil when nothing is missing.
    var exportWarning: String? {
        let names = project.features.filter { stops[$0.id] != nil }.map { "«\($0.title)»" }
        guard !names.isEmpty else { return nil }
        return (names.count == 1 ? "Falta un paso detenido: " : "Faltan \(names.count) pasos detenidos: ")
            + names.prefix(3).joined(separator: ", ") + (names.count > 3 ? "…" : ".")
    }

    @Published var face: UInt32?
    @Published var edge: UInt32?
    @Published var marks: [ViewportMark] = []
    @Published private(set) var location: URL?
    @Published private(set) var dirty = false
    @Published private(set) var session: AgentSession?
    @Published private(set) var preview: [Body]?
    @Published private(set) var featurePreview: [Body]?
    private var previewOwner: UUID?
    private var previewRequest: UUID?
    @Published private(set) var pendingAgentPlan: UUID?
    private var candidate: Project?
    private var candidateSettings: [String] = []
    private var candidateStops: [UUID: StepStop] = [:]
    @Published private(set) var chatPlan: ChatPlan?
    var onChatPlanEnd: ((UUID, ChatPlan.Status) -> Void)?
    var onDocumentReplaced: (() -> Void)?
    var hasProposal: Bool { pendingAgentPlan != nil || chatPlan != nil }
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    private(set) var audit: [String] = []
    private var undo: [Project] = []
    private var redo: [Project] = []
    var canUndo: Bool { !undo.isEmpty && !busy }
    var canRedo: Bool { !redo.isEmpty && !busy }

    private func work<T>(_ action: @escaping () throws -> T, failed: @escaping () -> Void = {}, done: @escaping (T) -> Void) {
        guard !busy else { return }
        busy = true
        Kernel.queue.async {
            let result = Result { try action() }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let value): done(value)
                case .failure(let error): self.issue = error.localizedDescription; failed()
                }
            }
        }
    }

    private func install(_ candidate: Project, _ output: [Body], _ stops: [UUID: StepStop], select: UUID?) {
        clearFeaturePreview()
        if let plan = pendingAgentPlan { finishPlan(plan, "stale_revision") }
        finishChatPlan(.stale)
        project = candidate
        suppressedBy = StepGraph(candidate).suppressedBy
        bodies = output
        self.stops = stops
        hidden.formIntersection(output.map(\.id))
        revision += 1
        meshRevision += 1
        selected = select
        face = nil
    }

    /// The new step that must leave the other equal pieces alone.
    @Published var soloStep: UUID?

    /// The bodies equal to this one, itself included.
    func equalPieces(_ id: UUID) -> [UUID] {
        let originals = project.originals
        return bodies.map(\.id).filter { originals[$0] == originals[id] }
    }

    /// How many equal pieces a new step can change, or why only its own. Nil when there are no others.
    func reach(of feature: Feature) -> (count: Int, issue: String?)? {
        guard !project.features.contains(where: { $0.id == feature.id }), let piece = project.reshaped(by: feature) else { return nil }
        let count = equalPieces(piece).count
        guard count > 1 else { return nil }
        if feature.formulas != nil && project.originals[piece] != piece {
            return (count, "Aplica la fórmula en la pieza original para cambiar todas las copias.")
        }
        var next = project
        next.features.append(feature)
        do { _ = try next.updatingCopies(of: feature.id) { _ in .zero } } catch { return (count, error.localizedDescription) }
        return (count, nil)
    }

    /// The edited project and the body to select in it. It may need the kernel.
    private func editing(_ feature: Feature) -> () throws -> (project: Project, piece: UUID) {
        let next = projectEditing(feature)
        guard soloStep != feature.id, let reach = reach(of: feature), reach.issue == nil else { return { (next, feature.id) } }
        return { try next.updatingCopies(of: feature.id) }
    }

    private func projectEditing(_ feature: Feature) -> Project {
        var next = project
        if let index = next.features.firstIndex(where: { $0.id == feature.id }) {
            next.features[index] = feature
        } else {
            next.features += feature.perRegion
            if case .transform(let base, let placement) = feature.operation, base == selected {
                for id in selectionIDs.dropFirst() {
                    next.features.append(Feature(operation: .transform(id, placement)))
                }
            }
        }
        return next
    }

    func checkFit() {
        guard selectionIDs.count == 2 else { return }
        let snapshot = project, ids = selectionIDs
        work({ try Kernel.overlap(snapshot,ids[0],ids[1]) }) { volume in
            self.issue = volume > 1e-7 ? "Interferencia de \(volume.formatted()) mm³." : "Sin volumen en común."
        }
    }

    func loadFace(_ support: SketchSupport, done: @escaping ([SIMD2<Double>]) -> Void) {
        let snapshot = project
        work({ try Kernel.faceTriangles(snapshot, support: support) }, done: done)
    }

    func previewFeature(_ feature: Feature) {
        guard !busy, !hasProposal else { return }
        clearFeaturePreview()
        let request = UUID()
        previewOwner = feature.id
        previewRequest = request
        let edit = editing(feature), shown = project
        work({ try Kernel.regenerate(edit().project, from: shown, needed: Set(feature.perRegion.map(\.id))).bodies }, failed: {
            if self.previewRequest == request { self.previewRequest = nil }
        }) { output in
            guard self.previewRequest == request else { return }
            self.featurePreview = output
            self.meshRevision += 1
        }
    }

    func clearFeaturePreview(for feature: UUID) {
        if previewOwner == feature { clearFeaturePreview() }
    }

    func clearFeaturePreview() {
        previewOwner = nil
        previewRequest = nil
        if featurePreview != nil {
            featurePreview = nil
            meshRevision += 1
        }
    }

    func apply(_ feature: Feature, onCommit: @escaping () -> Void = {}) {
        guard !busy else { return }
        clearFeaturePreview()
        let edit = editing(feature), shown = project
        work({
            let (next, piece) = try edit()
            let (candidate, output, stops) = try Kernel.regenerate(next, from: shown, needed: Set(feature.perRegion.map(\.id)))
            return (candidate, piece, output, stops)
        }) { candidate, piece, output, stops in
            self.undo.append(self.project)
            if self.undo.count > 20 { self.undo.removeFirst() }
            self.redo.removeAll()
            let added = candidate.features.dropFirst(self.project.features.count)
            self.install(candidate, output, stops, select: piece)
            if case .transform = feature.operation, added.count > 1 { self.selectionIDs = added.map(\.id) }
            self.dirty = true
            onCommit()
        }
    }

    func setVariables(_ source: String, completion: @escaping (String?) -> Void) {
        var next = project
        next.variables = source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : source
        next.schemaVersion = Project.currentVersion
        applySettings(next, completion: completion)
    }

    func changeConfiguration(_ change: ConfigurationChange, completion: @escaping (String?) -> Void) {
        do { try applySettings(project.configured(change), completion: completion) }
        catch { completion(error.localizedDescription) }
    }

    private func applySettings(_ next: Project, completion: @escaping (String?) -> Void) {
        guard !busy, !hasProposal else { completion("Termina la operación en curso."); return }
        let shown = project, selected = selected
        let needed = Set(next.features.map(\.id)).subtracting(stops.keys).subtracting(StepGraph(next).suppressedBy.keys)
        work({ try Kernel.regenerate(next, from: shown, needed: needed) }, failed: {
            let message = self.issue
            self.issue = nil
            completion(message)
        }) { candidate, output, stops in
            self.commit(candidate, output, stops)
            if shown.configurations?.active != candidate.configurations?.active && !output.contains(where: { $0.id == selected }) {
                // Do not silently select an unrelated export target in a multi-body variant.
                self.selected = output.count == 1 ? output.first?.id : nil
            } else {
                self.selected = selected
            }
            completion(nil)
        }
    }

    private(set) var suppressedBy: [UUID: UUID] = [:]

    func toggleSuppression(_ id: UUID, confirm: ([Feature]) -> Bool) {
        guard !busy, !hasProposal, let index = project.features.firstIndex(where: { $0.id == id }) else { return }
        var next = project
        if next.features[index].suppressed == true {
            next.features[index].suppressed = nil
        } else {
            guard suppressedBy[id] == nil else { return }
            next.features[index].suppressed = true
            let inactive = StepGraph(next).suppressedBy
            let affected = project.features.filter { $0.id != id && inactive[$0.id] == id && suppressedBy[$0.id] == nil }
            if !affected.isEmpty && !confirm(affected) { return }
        }
        next.schemaVersion = Project.currentVersion
        changeHistory(next, selecting: id)
    }

    func moveStep(_ id: UUID, up: Bool) {
        guard !busy, !hasProposal, let index = project.features.firstIndex(where: { $0.id == id }) else { return }
        let target = index + (up ? -1 : 1)
        guard project.features.indices.contains(target) else { return }
        var next = project
        next.features.swapAt(index, target)
        changeHistory(next, selecting: id)
    }

    private func changeHistory(_ next: Project, selecting id: UUID) {
        let shown = project
        clearFeaturePreview()
        work({ try Kernel.regenerate(next, from: shown) }) { candidate, output, stops in
            self.commit(candidate, output, stops)
            self.selected = id
        }
    }

    /// Takes a step out. Those built on it go on from what it was built on, and stop if they needed something it made.
    func remove(_ id: UUID) {
        guard !busy, !hasProposal else { return }
        clearFeaturePreview()
        let shown = project
        work({
            let item = try JSONDecoder().decode(AgentOperation.self, from: JSONEncoder().encode(["type": "remove_feature", "featureId": id.uuidString]))
            return try Kernel.regenerate(shown.applying([item]), from: shown)
        }) { candidate, output, stops in self.commit(candidate, output, stops) }
    }

    /// Names and components only: the bodies, the selection and what is hidden stay as they are.
    func organize(_ change: (inout Project) -> Void) {
        guard !busy, !hasProposal else { return }
        var next = project
        change(&next)
        guard zip(next.features, project.features).contains(where: { $0.name != $1.name || $0.component != $1.component }) else { return }
        clearFeaturePreview()
        undo.append(project)
        if undo.count > 20 { undo.removeFirst() }
        redo.removeAll()
        project = next
        stops = stops.mapValues { stop in
            guard case .dependency(let id) = stop.cause, let step = next.features.first(where: { $0.id == id }) else { return stop }
            return .waiting(for: step)
        }
        revision += 1
        dirty = true
    }

    func moveHistory(back: Bool) {
        guard let candidate = (back ? undo : redo).last else { return }
        work({ try Kernel.regenerate(candidate) }) { candidate, output, stops in
            if back {
                self.redo.append(self.project)
                self.undo.removeLast()
            } else {
                self.undo.append(self.project)
                self.redo.removeLast()
            }
            self.install(candidate, output, stops, select: output.last?.id)
            self.dirty = true
        }
    }

    func confirmDiscard() -> Bool {
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "¿Descartar los cambios sin guardar?"
        alert.addButton(withTitle: "Cancelar")
        alert.addButton(withTitle: "Descartar")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func new() {
        guard !busy, confirmDiscard() else { return }
        replace(with: Project(), bodies: [], stops: [:], url: nil)
        Kernel.forget()
    }

    private func replace(with next: Project, bodies: [Body], stops: [UUID: StepStop], url: URL?) {
        stopAgent()
        install(next, bodies, stops, select: bodies.last?.id)
        location = url
        dirty = false
        undo.removeAll()
        redo.removeAll()
        onDocumentReplaced?()
    }

    func open() {
        guard !busy, confirmDiscard() else { return }
        let panel = NSOpenPanel()
        // Documents were .foxium before the app was renamed.
        panel.allowedContentTypes = ["otriform", "foxium", "step", "stp", "catpart", "catproduct"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(from: url)
    }

    func openTransmissionExample() {
        guard !busy, confirmDiscard() else { return }
        guard let url = Bundle.main.url(forResource: "Transmision",withExtension: "otriform") else {
            issue = "No se encontró el ejemplo de transmisión."
            return
        }
        open(from: url,asCopy: true)
    }

    func open(from url: URL, asCopy: Bool = false) {
        let isCAD = ["step", "stp", "catpart", "catproduct"].contains(url.pathExtension.lowercased())
        work({
            if isCAD {
                let project = try Kernel.openCAD(url)
                return try Kernel.regenerate(project, from: Project())
            }
            let data = try Kernel.read(url)
            let document: Project
            do { document = try JSONDecoder().decode(Project.self, from: data) }
            catch is DecodingError { throw CADFailure.message("El documento Otriform está dañado o tiene un formato incompatible.") }
            return try Kernel.regenerate(document)
        }) { result in
            var document = result.0
            if asCopy { document.documentId = UUID() }
            self.replace(with: document, bodies: result.1, stops: result.2, url: asCopy || isCAD ? nil : url)
            if isCAD { self.dirty = true }
        }
    }

    func save(asNew: Bool = false) {
        guard !busy else { return }
        let url: URL
        if let location, !asNew {
            url = location
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.init(filenameExtension: "otriform") ?? .json]
            panel.nameFieldStringValue = "Pieza.otriform"
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            url = chosen
        }
        save(to: url)
    }

    func save(to url: URL) {
        var snapshot = project
        // Older readers would silently ignore arcs and openings in a polygon.
        snapshot.schemaVersion = Project.currentVersion
        work({
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            guard data.count <= Kernel.maxFileSize else { throw CADFailure.message("El documento supera 32 MiB.") }
            try data.write(to: url, options: .atomic)
        }) { _ in
            self.location = url
            self.dirty = false
        }
    }

    func importSTEP() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["step", "stp"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importSTEP(from: url)
    }

    func importSTEP(from url: URL) {
        work({ try Kernel.importSTEP(Kernel.read(url)) }) { data in
            self.apply(Feature(operation: .imported(data)))
        }
    }

    func export(stl: Bool, deflection: Double = 0.05) {
        guard !busy, let selected, bodies.contains(where: { $0.id == selected }),
              let url = exportDestination(ext: stl ? "stl" : "step") else { return }
        export(to: url, body: selected, stl: stl, deflection: deflection)
    }

    func exportCATPart() {
        guard !busy, let selected, bodies.contains(where: { $0.id == selected }),
              let url = exportDestination(ext: "CATPart") else { return }
        let snapshot = project
        work({
            try Kernel.exportCATPart(snapshot, body: selected).write(to: url, options: .atomic)
        }) { _ in }
    }

    private func exportDestination(ext: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = "Pieza\(project.configurationSuffix).\(ext)"
        return panel.runModal() == .OK ? panel.url : nil
    }

    func export(to url: URL, body selected: UUID, stl: Bool, deflection: Double = 0.05,
                completion: @escaping (Bool) -> Void = { _ in }) {
        let snapshot = project
        work({
            let data = try Kernel.export(snapshot, body: selected, stl: stl, deflection: deflection)
            try data.write(to: url, options: .atomic)
        }, failed: { completion(false) }) { _ in completion(true) }
    }
}

struct FaceClick: Equatable {
    let face: UInt32, count: Int
}

struct EditFields: View {
    let feature: Feature
    let bodies: [Body]
    let apply: (Feature) -> Void
    let preview: (Feature) -> Void
    let invalidatePreview: () -> Void
    let variableSource: String?
    let findSides: (Feature) async -> [DetailSide]
    let mark: ([ViewportMark]) -> Void
    /// A face picked in the view while this editor is open.
    var click: FaceClick? = nil
    /// The open paths a rib can follow.
    var paths: [(id: UUID, name: String)] = []
    /// The closed sketches and open paths a free sweep or a transition can use.
    var sectionSketches: [FreeformFields.Sketch] = []
    var routes: [FreeformFields.Sketch] = []
    /// The sketches sections are drawn in, to mark where each starts.
    var drawn: [UUID: Operation] = [:]
    /// The curves a pattern can follow.
    var curves: [(id: UUID, name: String)] = []
    @State private var sides: [DetailSide] = []
    @State private var entries: [String: String]
    @State private var errors: [String: String] = [:]
    private let previewAllowed: Bool
    private var canPreview: Bool { previewAllowed && errors.isEmpty }
    /// A stopped step needs another face or edge first.
    private let applyAllowed: Bool
    private var canApply: Bool { applyAllowed && errors.isEmpty }
    let reach: (Feature) -> (count: Int, issue: String?)?
    @Binding var soloStep: UUID?
    @State private var operation: Operation
    /// The profile of this step, when it builds it region by region.
    let sketch: PolygonSketch?
    private let choices: [UUID]
    private let several: Bool
    @State private var regions: [UUID]?

    init(feature: Feature, sketch: PolygonSketch?, isNew: Bool, bodies: [Body], variables: String?, canPreview: Bool, canApply: Bool,
         reach: @escaping (Feature) -> (count: Int, issue: String?)?, soloStep: Binding<UUID?>, preview: @escaping (Feature) -> Void,
         invalidatePreview: @escaping () -> Void, findSides: @escaping (Feature) async -> [DetailSide] = { _ in [] },
         mark: @escaping ([ViewportMark]) -> Void = { _ in }, click: FaceClick? = nil, paths: [(id: UUID, name: String)] = [],
         curves: [(id: UUID, name: String)] = [], sectionSketches: [FreeformFields.Sketch] = [], routes: [FreeformFields.Sketch] = [], drawn: [UUID: Operation] = [:], apply: @escaping (Feature) -> Void) {
        self.paths = paths
        self.curves = curves
        self.sectionSketches = sectionSketches
        self.routes = routes
        self.drawn = drawn
        self.click = click
        self.findSides = findSides
        self.mark = mark
        self.feature = feature
        self.bodies = bodies
        variableSource = variables
        _entries = State(initialValue: feature.formulas ?? [:])
        previewAllowed = canPreview
        applyAllowed = canApply
        self.reach = reach
        _soloStep = soloStep
        self.preview = preview
        self.invalidatePreview = invalidatePreview
        self.apply = apply
        _operation = State(initialValue: feature.operation)
        self.sketch = sketch
        choices = sketch?.regionChoices ?? []
        several = isNew && !feature.operation.takesOneRegion
        _regions = State(initialValue: feature.regions)
    }

    private func number(_ key: String, _ label: String, _ value: Double) -> some View {
        let text = Binding<String>(get: {
            entries[key] ?? value.formatted(.number.grouping(.never).precision(.significantDigits(1...15)))
        }, set: { input in
            entries[key] = input
            invalidatePreview()
            do {
                operation = try operation.resolving([key: input], in: Variables(variableSource))
                errors[key] = nil
            } catch { errors[key] = error.localizedDescription }
        })
        return VStack(alignment: .trailing, spacing: 2) {
            TextField(label, text: text).help("Número o fórmula. Define variables en Crear → Variables del documento.")
            if let error = errors[key] {
                Text(error).font(.caption).foregroundStyle(.red)
            } else if let input = entries[key], !isLiteral(input) {
                Text("= " + value.formatted()).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func isLiteral(_ text: String) -> Bool {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) != nil
    }

    private func clearEntry(_ key: String) {
        entries[key] = nil
        errors[key] = nil
    }

    private func planePicker(_ plane: Plane, _ change: @escaping (Plane) -> Operation) -> some View {
        Picker("Plano", selection: Binding(get: { plane }, set: { operation = change($0) })) {
            ForEach(Plane.allCases) { Text($0.title).tag($0) }
        }
    }

    private func clearance(_ set: @escaping (Double) -> Void) -> some View {
        Menu("Paso libre para tornillo") {
            ForEach(Metric.allCases, id: \.self) { metric in
                let size = metric.rawValue, mm = metric.dimensions.hole
                Button("M\(size) · Ø\(mm.formatted()) mm") { clearEntry("diameter"); set(mm) }
            }
        }
    }

    private func drilling(_ id: UUID, _ pattern: Drilling) -> some View {
        let binding = Binding(get: { pattern }, set: { operation = .drill(id,$0) })
        return Group {
            Picker("Distribución", selection: binding.layout) {
                ForEach(Drilling.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            planePicker(pattern.plane) { plane in
                var d = pattern
                d.plane = plane
                return .drill(id,d)
            }
            number("u", "Centro U", pattern.u)
            number("v", "Centro V", pattern.v)
            number("diameter", "Diámetro", pattern.diameter)
            clearance { binding.diameter.wrappedValue = $0 }
            Toggle("Avellanar 90°", isOn: Binding(get: { pattern.countersink != nil }, set: { on in
                clearEntry("outer")
                binding.countersink.wrappedValue = on ? pattern.diameter * 2 : nil
            }))
            if let outer = pattern.countersink {
                number("outer", "Ø exterior", outer)
                Text("Entrada desde el extremo positivo del eje. Usa una superficie superior plana.").font(.caption)
            }
            if pattern.layout == .grid {
                Stepper("Columnas · \(pattern.columns)", value: binding.columns, in: 1...64)
                Stepper("Filas · \(pattern.rows)", value: binding.rows, in: 1...64)
                number("pitchU", "Paso U", pattern.pitchU)
                number("pitchV", "Paso V", pattern.pitchV)
            } else {
                Stepper("Cantidad · \(pattern.columns)", value: binding.columns, in: 2...64)
                number("radius", "Radio", pattern.radius)
                number("angle", "Inicio (°)", pattern.angle)
            }
        }
    }

    private var edited: Feature {
        var edited = feature
        edited.operation = operation
        let formulas = entries.filter { !isLiteral($0.value) }
        edited.formulas = formulas.isEmpty ? nil : formulas
        // A profile with a single region needs no name for it.
        if !choices.isEmpty { edited.regions = choices.count > 1 ? regions : nil }
        return edited
    }

    var body: some View {
        Form {
            switch operation {
            case .box(let x, let y, let z):
                number("width", "Ancho X", x)
                number("length", "Largo Y", y)
                number("height", "Altura Z", z)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .cylinder(let r, let h):
                number("radius", "Radio", r)
                number("height", "Altura", h)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .ellipse(let plane, let u, let v, let a, let b):
                planePicker(plane) { .ellipse($0,u,v,a,b) }
                number("u", "Centro U", u)
                number("v", "Centro V", v)
                number("a", "Semieje U", a)
                number("b", "Semieje V", b)
                SketchCanvas(plane: plane, circle: true, u: u, v: v, width: a, length: b, ellipseRadiusV: b) {
                    clearEntry("u"); clearEntry("v")
                    operation = .ellipse(plane,$0,$1,a,b)
                }
            case .sketch(let plane, let circle, let u, let v, let w, let l):
                planePicker(plane) { .sketch($0, circle, u, v, w, l) }
                number("u", "Posición U", u)
                number("v", "Posición V", v)
                number(circle ? "radius" : "width", circle ? "Radio" : "Ancho", w)
                if !circle {
                    number("length", "Largo", l)
                }
                SketchCanvas(plane: plane, circle: circle, u: u, v: v, width: w, length: l) { nextU, nextV in
                    clearEntry("u"); clearEntry("v")
                    operation = .sketch(plane, circle, nextU, nextV, w, l)
                }
            case .polygon(let profile):
                Text("\(profile.planeName) · \(profile.vertices.count) vértices")
            case .path3D(let path):
                Text("\(path.points.count) puntos")
            case .extrude(let id, let height), .twoSided(let id, let height, _):
                if case .twoSided(_, _, let reverse) = operation {
                    number("height", "Altura", height)
                    number("reverse", "Lado opuesto", reverse)
                    Button("Un solo sentido") { clearEntry("reverse"); operation = .extrude(id, height) }
                } else {
                    number("height", "Altura", height)
                    Button("Ambos sentidos") { operation = .twoSided(id,height, height) }
                }
                Button("Previsualizar") { preview(edited) }
                    .disabled(!canPreview || needsRegion(regions, among: choices))
            case .drill(let id, let pattern):
                drilling(id,pattern)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .pattern(let base, let tool, let pattern):
                let binding = Binding(get: { pattern }, set: { operation = .pattern(base, tool, $0) })
                Stepper("Repeticiones: \(pattern.count)", value: binding.count, in: 2...128)
                number("angle", "Giro por repetición (°)", pattern.step.degrees)
                number("x", "Paso X (mm)", pattern.step.x)
                number("y", "Paso Y (mm)", pattern.step.y)
                number("z", "Paso Z (mm)", pattern.step.z)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .mirror(let id, let plane, let offset):
                planePicker(plane) { .mirror(id,$0,offset) }
                number("offset", "Desfase (mm)", offset)
                Text("Conserva el original y crea una copia reflejada.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .press(_, let face, let distance, _):
                Text("Cara \(face) · Positivo añade material, negativo corta.").font(.caption)
                number("distance", "Distancia (mm)", distance)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .bend(let bend):
                // Reads the live value: a field committing late must not restore a removed bend.
                SheetBendEditor(bend:Binding(get:{ if case .bend(let live) = operation { live } else { bend } },
                                             set:{ operation = .bend($0) }))
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .bearing(let bearing):
                let parameters = Binding(get: { bearing },set: { operation = .bearing($0) })
                number("bore", "Ø interior", bearing.bore)
                number("outer", "Ø exterior", bearing.outer)
                number("width", "Ancho", bearing.width)
                number("ball", "Ø bola", bearing.ball)
                Stepper("Bolas · \(bearing.count)",value: parameters.count,in: 3...48)
                Text("Dos aros y bolas sin jaula. Medidas en mm.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .transmission(let driver,let follower,let angle):
                number("angle", "Orientación (°)", angle)
                Text("0° sitúa la rueda conducida a la derecha de la motriz. El módulo debe coincidir.").font(.caption)
                if let a = bodies.first(where: { $0.id == driver })?.motion?.wheel,
                   let b = bodies.first(where: { $0.id == follower || $0.id == feature.id })?.motion?.wheel {
                    let distance = (a.gear.pitchDiameter+b.gear.pitchDiameter)/2
                    Text("Entre ejes · \(distance.formatted()) mm")
                    Text("Dientes · \(a.gear.teeth) → \(b.gear.teeth)")
                }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .gear(let gear):
                let parameters = Binding(get: { gear }, set: { operation = .gear($0) })
                LabeledContent("Dientes") {
                    TextField("Dientes",value: parameters.teeth,format: .number).labelsHidden()
                    Stepper("Dientes",value: parameters.teeth,in: 18...120).labelsHidden()
                }
                number("module", "Módulo (mm)", gear.module)
                number("thickness", "Espesor", gear.thickness)
                number("bore", "Ø agujero", gear.bore)
                Text("Ø primitivo \(gear.pitchDiameter.formatted()) mm")
                Text("Ø exterior \((gear.pitchDiameter+2*gear.module).formatted()) mm")
                Text("18–120 dientes · Presión de 20°. Usa 0 para omitir el agujero.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .joint(let fixed, let moving, let joint):
                let values = Binding(get: { joint }, set: { operation = .joint(fixed,moving,$0) })
                Picker("Eje",selection: values.axis) {
                    ForEach(RotationAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if joint.kind == .hinge {
                    Text("Pivote relativo al centro de la caja envolvente del primer cuerpo (mm).").font(.caption)
                    number("x", "Pivote X", joint.pivotOffset.x)
                    number("y", "Pivote Y", joint.pivotOffset.y)
                    number("z", "Pivote Z", joint.pivotOffset.z)
                }
                number("lower", "Mínimo", joint.lower)
                number("upper", "Máximo", joint.upper)
                number("position", "Posición (\(joint.unit))", joint.position)
                if joint.lower < joint.upper && joint.lower >= -10000 && joint.upper <= 10000 {
                    Slider(value: values.position,in: joint.lower...joint.upper) { editing in
                        if !editing && canPreview { preview(edited) }
                    }.accessibilityLabel("Posición de la articulación")
                    .disabled(entries["position"] != nil)
                }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .hardware(let part, let size, let depth):
                Picker("Componente", selection: Binding(get: { part }, set: { operation = .hardware($0,size, depth) })) {
                    ForEach(Fastener.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Métrica", selection: Binding(get: { size }, set: { operation = .hardware(part,$0, depth) })) {
                    ForEach(Metric.allCases, id: \.self) { Text("M\($0.rawValue)").tag($0) }
                }
                if part.variableLength {
                    number("length", "Longitud (mm)", depth)
                }
                if part != .washer {
                    Text("Paso \(size.dimensions.pitch.formatted()) mm · Rosca derecha de 60°").font(.caption)
                }
                Text("Modelo de referencia. Verifica holguras antes de fabricar.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .mate(let fixed, let moving, let axis, let gap):
                Picker("Eje", selection: Binding(get: { axis }, set: { operation = .mate(fixed,moving,$0, gap) })) {
                    ForEach(RotationAxis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                number("gap", "Separación", gap)
                Text("Centra el segundo cuerpo sobre el extremo positivo del primero según sus cajas envolventes.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .loft(_, _, let height):
                number("distance", "Distancia", height)
                Text("El segundo perfil se desplaza a lo largo de la normal al plano.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .sweep(_, let radius):
                number("radius", "Radio (mm)", radius)
                Text("La sección circular recorre el perfil o la trayectoria de P1 al último punto, omitiendo el cierre.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .revolve(_, let angle):
                number("angle", "Giro (°)", angle)
                Text("Eje V del boceto. El perfil debe estar en U ≥ 0.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .relief(let id, let depth, let cut):
                Picker("Operación", selection: Binding(get: { cut }, set: { operation = .relief(id,depth,$0) })) {
                    Text("Cortar").tag(true)
                    Text("Añadir").tag(false)
                }.pickerStyle(.segmented)
                number("depth", "Profundidad", depth)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .profileSweep, .guidedLoft:
                FreeformFields(operation: $operation, sketches: sectionSketches, paths: routes)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .featurePattern(_, let pattern):
                Picker("Tipo", selection: Binding(get: { pattern.kind }, set: { kind in
                    ["distance", "angle", "offset"].forEach(clearEntry)
                    update { $0.kind = kind }
                })) {
                    ForEach(Distribution.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if pattern.kind != .mirror {
                    Stepper("Instancias, con la original: \(pattern.count)", value: Binding(get: { pattern.count }, set: { n in update { $0.count = n } }), in: 2...128)
                }
                if pattern.kind != .curve {
                    Picker(pattern.kind == .linear ? "Dirección" : pattern.kind == .circular ? "Eje" : "Plano perpendicular a",
                           selection: Binding(get: { pattern.axis }, set: { axis in update { $0.axis = axis } })) {
                        ForEach(RotationAxis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }
                switch pattern.kind {
                case .linear: number("distance", "Paso (mm)", pattern.spacing)
                case .circular:
                    number("angle", "Ángulo total (°)", pattern.angle)
                    ForEach(0..<3, id: \.self) { i in
                        TextField("Centro " + ["X", "Y", "Z"][i], value: Binding(get: { pattern.center[i] }, set: { value in update { $0.center[i] = value } }),
                                  format: .number)
                    }
                case .mirror: number("offset", "Posición del plano (mm)", pattern.offset)
                case .curve:
                    Picker("Curva", selection: Binding(get: { pattern.path }, set: { path in update { $0.path = path } })) {
                        Text("Sin elegir").tag(UUID?.none)
                        ForEach(curves, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Toggle("Girar con la curva", isOn: Binding(get: { pattern.follow == true }, set: { on in update { $0.follow = on ? true : nil } }))
                    Toggle("Empezar por el otro extremo", isOn: Binding(get: { pattern.reversed == true }, set: { on in update { $0.reversed = on ? true : nil } }))
                }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || (pattern.kind == .curve && pattern.path == nil))
            case .hole(let id, let plane, let u, let v, let diameter):
                planePicker(plane) { .hole(id, $0, u, v, diameter) }
                number("u", "Centro U", u)
                number("v", "Centro V", v)
                number("diameter", "Diámetro", diameter)
                clearance { operation = .hole(id,plane,u,v,$0) }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .detail(_, let detail, let size) where detail.kind == .draft:
                Text(detail.scope).foregroundStyle(.secondary)
                number("angle", "Ángulo (°)", size)
                Picker("Sentido", selection: Binding(get: { detail.outward == true }, set: { out in change { $0.outward = out ? true : nil } })) {
                    Text("Hacia dentro").tag(false)
                    Text("Hacia fuera").tag(true)
                }.pickerStyle(.segmented)
                let faces = input?.faceNumbers ?? []
                Picker("Cara neutra", selection: Binding(get: { detail.face }, set: { face in
                    change {
                        ($0.face, $0.faceReference) = (face, nil)
                        $0.walls?.removeAll { $0.face == face }
                    }
                })) {
                    ForEach(faces, id: \.self) { Text("Cara \($0)").tag($0) }
                }
                Menu("Paredes: \(detail.walls?.count ?? 0)") {
                    ForEach(faces.filter { $0 != detail.face }, id: \.self) { face in
                        Toggle("Cara \(face)", isOn: Binding(get: { detail.walls?.contains { $0.face == face } == true },
                                                             set: { _ in change { $0.toggle(wall: face) } }))
                    }
                }
                Button("Quitar paredes") { change { $0.walls = [] } }.disabled(detail.walls?.isEmpty != false)
                Text("Haz clic en las caras del cuerpo para añadir o quitar paredes. La flecha marca hacia dónde se desmolda.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || detail.walls?.isEmpty != false)
            case .detail(_, let detail, let size) where detail.kind == .rib:
                Text(detail.scope).foregroundStyle(.secondary)
                Picker("Trazado", selection: Binding(get: { detail.path }, set: { path in change { $0.path = path } })) {
                    ForEach(paths, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Cara de apoyo", selection: Binding(get: { detail.face }, set: { face in
                    change { ($0.face, $0.faceReference) = (face, nil) }
                })) {
                    ForEach(input?.faceNumbers ?? [], id: \.self) { Text("Cara \($0)").tag($0) }
                }
                number("thickness", "Espesor (mm)", size)
                Picker("Lado", selection: Binding(get: { detail.side ?? 0 }, set: { side in change { $0.side = side == 0 ? nil : side } })) {
                    Text("Izquierda").tag(1)
                    Text("Centrado").tag(0)
                    Text("Derecha").tag(-1)
                }.pickerStyle(.segmented)
                Picker("Terminación", selection: Binding(get: { detail.second == nil }, set: { contact in
                    clearEntry("height")
                    change { $0.second = contact ? nil : 10 }
                })) {
                    Text("Altura fija").tag(false)
                    Text("Primer contacto").tag(true)
                }.pickerStyle(.segmented)
                if let height = detail.second { number("height", "Altura (mm)", height) }
                Toggle("Invertir dirección", isOn: Binding(get: { detail.reversed == true }, set: { on in change { $0.reversed = on ? true : nil } }))
                Text("El trazado se mide desde el centro de la cara, sobre los ejes U y V que marca la vista.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || detail.path == nil)
            case .detail(let id, let detail, let size):
                Text(detail.scope).foregroundStyle(.secondary)
                number("size", detail.kind.dimension + " (mm)", size)
                if let second = detail.second {
                    number("size2", detail.kind.secondDimension + " (mm)", second)
                    Button(detail.kind == .variableFillet ? "Intercambiar inicio y fin" : "Intercambiar caras A y B") {
                        guard let other = sides.first(where: { $0.number != detail.anchorNumber }) else { return }
                        var next = detail
                        (next.anchor, next.anchorNumber) = (nil, other.number)
                        operation = .detail(id, next, size)
                    }.disabled(sides.count != 2)
                    // The same the marks in the view say, for those who do not see them.
                    ForEach(marks, id: \.text) { item in
                        Text("\(item.text) en (\([item.at.x, item.at.y, item.at.z].map { $0.formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: "; ")))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if detail.kind == .shell {
                    Text("Se elimina la cara elegida y las paredes crecen hacia dentro.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .transform(let id, let motion):
                number("x", "X (mm)", motion.x)
                number("y", "Y (mm)", motion.y)
                number("z", "Z (mm)", motion.z)
                Picker("Eje", selection: Binding(get: { motion.axis }, set: { axis in
                    var next = motion
                    next.axis = axis
                    operation = .transform(id, next)
                })) {
                    ForEach(RotationAxis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                number("angle", "Giro (°)", motion.degrees)
                Text(motion.pivot.map { "Giro alrededor de (\($0.x.formatted()), \($0.y.formatted()), \($0.z.formatted())) antes del desplazamiento." }
                     ?? "Giro alrededor del centro de cada cuerpo antes del desplazamiento.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
            case .cut(let base, let tool), .common(let base, let tool), .fuse(let base, let tool):
                if let index = bodies.firstIndex(where: { $0.id == base }) {
                    Text("Base · Cuerpo \(index + 1)")
                    Picker("Herramienta", selection: Binding(get: { tool }, set: { id in
                        switch operation {
                        case .cut: operation = .cut(base, id)
                        case .fuse: operation = .fuse(base, id)
                        default: operation = .common(base, id)
                        }
                    })) {
                        ForEach(Array(bodies.enumerated()), id: \.element.id) { index, body in
                            if body.id != base { Text("Cuerpo \(index + 1)").tag(body.id) }
                        }
                    }
                    Button("Previsualizar") { preview(edited) }.disabled(!canPreview || needsRegion(regions, among: choices))
                } else {
                    Text("Edita las operaciones anteriores para modificar los cuerpos de entrada.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .imported:
                Text("Sólido base importado")
            }
            if let sketch, choices.count > 1 || needsRegion(regions, among: choices) {
                RegionPicker(sketch: sketch, choices: choices, several: several, chosen: $regions)
            }
            if let (count, issue) = reach(edited) {
                if let issue {
                    Text("Se aplicará solo a esta pieza. \(issue)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Picker("Piezas iguales", selection: Binding(get: { soloStep == feature.id }, set: { solo in
                        soloStep = solo ? feature.id : nil
                        invalidatePreview()
                    })) {
                        Text("Cambiar las \(count)").tag(false)
                        Text("Solo esta").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
            }
            if case .polygon = operation {
                Button("Editar boceto…") { apply(edited) }.disabled(!canApply || needsRegion(regions, among: choices))
            } else if case .path3D = operation {
                Button("Editar trayectoria…") { apply(edited) }.disabled(!canApply)
            } else {
                Button("Aplicar") { apply(edited) }.keyboardShortcut(.defaultAction).disabled(!canApply || needsRegion(regions, among: choices))
            }
        }
        // Keeps the measures typed so far when another face or edge is chosen.
        .onChange(of: feature.operation.selection) { _, chosen in operation.selection = chosen }
        .task(id: [operation.selection?.face, operation.selection?.edge]) {
            guard operation.selection?.anchoring != nil else { return }
            sides = await findSides(edited)
            if var selection = operation.selection, selection.anchor == nil, selection.anchorNumber == nil, let first = sides.first {
                selection.anchorNumber = first.number
                operation.selection = selection
            }
        }
        .onChange(of: click) { _, now in clicked(now) }
        .onAppear { mark(marks) }
        .onChange(of: marks) { _, now in mark(now) }
        .onChange(of: regions) { _, _ in invalidatePreview() }
        .onChange(of: operation) { old, new in chose(old, new) }
        .onDisappear {
            invalidatePreview()
            mark([])
        }
    }

    private func change(_ edit: (inout Detail) -> Void) {
        guard case .detail(let id, var detail, let size) = operation else { return }
        edit(&detail)
        operation = .detail(id, detail, size)
    }

    private func update(_ edit: (inout Distribution) -> Void) {
        guard case .featurePattern(let seed, var pattern) = operation else { return }
        edit(&pattern)
        operation = .featurePattern(seed: seed, distribution: pattern)
    }

    private func chose(_ old: Operation, _ new: Operation) {
        // A preview would stop the clicks that choose the walls.
        if canApply && old.selection != new.selection && new.selection?.walls == nil { preview(edited) } else { invalidatePreview() }
    }

    private func clicked(_ click: FaceClick?) {
        guard let click, case .detail(let id, var detail, let size) = operation, detail.kind == .draft else { return }
        detail.toggle(wall: click.face)
        operation = .detail(id, detail, size)
    }

    /// The body a detail works on, or the one it gave: a draft keeps the numbers of the faces.
    private var input: SolidBody? {
        guard case .detail(let id, _, _) = operation else { return nil }
        return bodies.first { $0.id == id } ?? bodies.first { $0.id == feature.id }
    }

    /// The neutral face, the walls and the way out of the mould.
    private var draftMarks: [ViewportMark] {
        guard case .detail(_, let detail, _) = operation, detail.kind == .draft, let body = input,
              let neutral = body.face(detail.face) else { return [] }
        let way = neutral.normal * (detail.outward == true ? 1 : -1)
        let size = body.maximum - body.minimum, reach = max(size.x, size.y, size.z) * 0.4
        return (detail.walls ?? []).compactMap { wall in body.face(wall.face).map { ViewportMark(text: "Pared \(wall.face)", at: $0.centre) } }
            + [ViewportMark(text: "Neutra", at: neutral.centre),
               ViewportMark(text: "Extracción", at: neutral.centre + way * reach, from: neutral.centre)]
    }

    /// The origin and axes the path of a rib is measured on, and where it grows.
    private var ribMarks: [ViewportMark] {
        guard case .detail(_, let detail, _) = operation, detail.kind == .rib, let body = input,
              let face = body.face(detail.face) else { return [] }
        // The same frame the engine gives a planar face.
        let normal = face.normal, seed: SIMD3<Float> = abs(normal.x) < 0.95 ? [1, 0, 0] : [0, 1, 0]
        let u = normalize(seed - normal * dot(seed, normal)), v = cross(normal, u)
        let size = body.maximum - body.minimum, reach = max(size.x, size.y, size.z) * 0.3
        return [ViewportMark(text: "Origen", at: face.centre),
                ViewportMark(text: "U", at: face.centre + u * reach, from: face.centre),
                ViewportMark(text: "V", at: face.centre + v * reach, from: face.centre),
                ViewportMark(text: "Crece", at: face.centre + normal * (detail.reversed == true ? -reach : reach), from: face.centre)]
    }

    /// Where each section starts, joined in order. Sections drawn on a face are left out: their frame is in the engine.
    private var sectionMarks: [ViewportMark] {
        let placed = operation.sections.compactMap { use in try? Freeform.place(use, in: drawn) { _ in throw CADFailure.message("") } }
        var previous: SIMD3<Float>?
        return zip(placed, placed.starts()).enumerated().map { i, pair in
            let (section, start) = pair
            let at = SIMD3<Float>(section.corners.indices.contains(start) ? section.corners[start] : section.centre)
            defer { previous = at }
            return ViewportMark(text: "\(i + 1)", at: at, from: previous)
        }
    }

    /// Start and end, or faces A and B, of a detail with two measures; or those of a draft or a rib.
    private var marks: [ViewportMark] {
        if !sectionMarks.isEmpty { return sectionMarks }
        if !ribMarks.isEmpty { return ribMarks }
        if !draftMarks.isEmpty { return draftMarks }
        guard let selection = operation.selection, let anchoring = selection.anchoring else { return [] }
        let names = anchoring == .ends ? ["Inicio", "Fin"] : ["A", "B"]
        return sides.map { ViewportMark(text: names[$0.number == selection.anchorNumber ? 0 : 1], at: SIMD3<Float>($0.at)) }
            .sorted { $0.text == names[0] && $1.text != names[0] }
    }
}

private struct EditorIdentity: Hashable {
    let feature: UUID
    let revision: Int
    let repairing: Bool
}

private struct ToolLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) {
            configuration.icon.font(.system(size: 16, weight: .medium)).frame(height: 19)
            configuration.title.font(.system(size: 11, weight: .medium)).lineLimit(1)
        }
        .frame(minWidth: 51).padding(.horizontal, 4).padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

/// The history as listed. A closed batch shows only the bodies it left, which are the parts of the design.
enum HistoryRow: Identifiable {
    case batch(Batch, count: Int)
    case step(Feature, grouped: Bool)

    var id: UUID {
        switch self {
        case .batch(let batch, _): batch.id
        case .step(let feature, _): feature.id
        }
    }

    static func rows(_ features: [Feature], bodies: Set<UUID>, expanded: Set<UUID>) -> [HistoryRow] {
        // Copies that follow a later change of their original stay listed with their batch.
        let batches = Dictionary(grouping: features, by: { $0.batch?.id })
        var rows: [HistoryRow] = [], listed: Set<UUID> = []
        for feature in features {
            guard let batch = feature.batch, let steps = batches[batch.id], steps.count > 1 else {
                rows.append(.step(feature, grouped: false))
                continue
            }
            guard listed.insert(batch.id).inserted else { continue }
            rows.append(.batch(batch, count: steps.count))
            rows += steps.filter { expanded.contains(batch.id) || bodies.contains($0.id) }.map { .step($0, grouped: true) }
        }
        return rows
    }
}

extension Feature {
    /// The same step on another face or edge of its body, one-based. Nil when what was chosen does not fit it.
    func repaired(body: UUID?, face: UInt32?, edge: UInt32?) -> Feature? {
        guard let old = operation.selection, old.body == body, let number = old.edge == 0 ? face : edge, number > 0 else { return nil }
        var next = self
        var chosen = old.edge == 0 ? Selection(body: old.body, face: number, edge: 0) : Selection(body: old.body, face: 0, edge: number)
        chosen.walls = old.walls?.filter { $0.face != number }
        next.operation.selection = chosen
        return next
    }
}

extension StepStop {
    /// The step to repair instead of this one.
    var origin: UUID? { if case .dependency(let id) = cause { id } else { nil } }

    static func count(_ steps: Int) -> String { steps == 1 ? "1 paso detenido" : "\(steps) pasos detenidos" }
}

extension Project {
    /// What goes away with a step. A sketch on a face and its cuts are only worth something together.
    func removal(of feature: Feature) -> [Feature] {
        let sketch: UUID
        switch feature.operation {
        case .polygon: sketch = feature.id
        // Later steps go on from the body, not from the sketch.
        case .relief(let id, _, _) where features.contains { $0.operation.inputs.contains(feature.id) }: sketch = id
        default: return [feature]
        }
        return features.filter { if case .relief(sketch, _, _) = $0.operation { true } else { $0.id == sketch } }
    }
}

struct StepLabel: View {
    let title: String
    let icon: String
    let stop: StepStop?
    /// Title of the step this one waits for.
    let origin: String?
    var suppression: String? = nil

    var body: some View {
        if let suppression {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(suppression).font(.caption)
                }
            } icon: { Image(systemName: "pause.circle") }
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        } else if let stop {
            let state = origin.map { "Espera a «\($0)»" } ?? "Detenido"
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(state).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            .accessibilityElement(children: .ignore)
            // A row of a list only says the label.
            .accessibilityLabel("\(title). \(state). \(stop.message)")
        } else {
            Label(title, systemImage: icon)
        }
    }
}

/// Why the step stopped and the ways out.
struct StopPanel: View {
    let feature: Feature
    let stop: StepStop
    /// The step to repair first, when it is not this one.
    let origin: String?
    /// The body to choose on.
    let input: Body?
    let inputName: String
    let choosing: Bool
    let canChange: Bool
    let start: () -> Void
    let choose: (UInt32) -> Void
    let goToOrigin: () -> Void
    let remove: () -> Void

    var body: some View {
        let selection = feature.operation.selection, onEdge = selection?.edge ?? 0 != 0
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(stop.message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true) }
            if let origin {
                Button("Ir a «\(origin)»", systemImage: "arrow.turn.up.left", action: goToOrigin)
            } else if stop.cause != .unsupported, let input, let selection {
                Button(onEdge ? "Elegir otra arista" : "Elegir otra cara", systemImage: "cursorarrow.click", action: start).disabled(!canChange)
                if choosing {
                    if selection.isPinned {
                        Text(onEdge ? "⌥ + clic en una arista de «\(inputName)»." : "Haz clic en una cara de «\(inputName)».")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    // The way to choose without a pointer.
                    // shortcut: a flat menu, group it if pieces with thousands of edges make it slow
                    Picker(onEdge ? "Arista" : "Cara", selection: Binding(get: { selection.isPinned ? 0 : max(selection.face, selection.edge) },
                                                                        set: { if $0 != 0 { choose($0) } })) {
                        Text("Sin elegir").tag(UInt32(0))
                        ForEach(onEdge ? Set(input.outlines.map(\.face)).sorted() : Set(input.vertices.map { $0.face + 1 }).sorted(), id: \.self) {
                            Text("\($0)").tag($0)
                        }
                    }
                }
            }
            Button("Eliminar paso", systemImage: "trash", role: .destructive, action: remove).disabled(!canChange)
        }
    }
}

private struct BatchHeader: View {
    let title: String
    let count: Int
    let stopped: Int
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.caption2.bold()).rotationEffect(.degrees(open ? 90 : 0))
                Text(title).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 4)
                if stopped > 0 {
                    Label { Text("\(stopped)") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }.font(.caption).fixedSize()
                }
                Text("\(count) pasos").font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help((stopped > 0 ? StepStop.count(stopped) + ". " : "") + (open ? "Mostrar solo las piezas de «\(title)»" : "Mostrar todos los pasos de «\(title)»"))
        .accessibilityLabel("\(title), \(count) pasos" + (stopped > 0 ? ", " + StepStop.count(stopped) : ""))
        .accessibilityValue(open ? "Desplegado" : "Plegado")
    }
}

struct WorkspaceView: View {
    @ObservedObject var store: Workspace
    @State private var draft: Feature?
    @StateObject private var chat: ChatSession
    @State private var showChat = false
    @State private var partsReport: PartsReport?
    @State private var drawing = false
    @State private var editingVariables = false
    @State private var editingConfigurations = false
    @State private var simulating = false
    @State private var exploding = false
    @State private var milling = false
    @State private var surfacing = false
    @State private var analyzingBar = false
    @State private var faceTriangles: [SIMD2<Double>] = []
    @State private var polygonEditor: Feature?
    @State private var camera = "Isométrica"
    @State private var cameraAction = 0
    @State private var deflection = 0.05
    @State private var showGrid = true
    @State private var section: SectionCut?
    @State private var showAxes = true
    @State private var showDimensions = false
    @State private var showEdges = true
    @State private var showHistory = true
    @State private var sidebarTab: SidebarTab?
    @State private var expanded: Set<UUID> = []
    @State private var showInspector = true
    /// The step the history must bring into view.
    @State private var goal: UUID?
    @State private var wallClick: FaceClick?
    @State private var removal: (plan: UUID, title: String)?

    init(store: Workspace) {
        self.store = store
        _chat = StateObject(wrappedValue: ChatSession(store: store))
    }

    private func orient(_ preset: String) {
        if preset == "Libre" && camera == preset { return }
        camera = preset
        cameraAction += 1
    }

    /// Open paths made before this step, or all of them for a new one.
    private func openPaths(before step: UUID) -> [(id: UUID, name: String)] {
        store.project.features.prefix { $0.id != step }.compactMap { feature in
            guard case .polygon(let profile) = feature.operation, profile.isPath else { return nil }
            return (feature.id, feature.title)
        }
    }

    private func sectionSketches(before step: UUID) -> [FreeformFields.Sketch] {
        store.project.features.prefix { $0.id != step }.compactMap { feature in
            if case .polygon(let profile) = feature.operation, !profile.isPath {
                return FreeformFields.Sketch(id: feature.id, name: feature.title, regions: profile.regionChoices,
                                             points: profile.loops.count == 1 && profile.bores.isEmpty ? profile.loops[0].points.count : 0)
            }
            return feature.operation.section == nil ? nil : FreeformFields.Sketch(id: feature.id, name: feature.title)
        }
    }

    private func routeSketches(before step: UUID) -> [FreeformFields.Sketch] {
        store.project.features.prefix { $0.id != step }.compactMap { feature in
            switch feature.operation {
            case .path3D: return FreeformFields.Sketch(id: feature.id, name: feature.title)
            case .polygon(let path) where path.isPath && path.support == nil: return FreeformFields.Sketch(id: feature.id, name: feature.title)
            default: return nil
            }
        }
    }

    /// Paths and sketches a pattern can follow, made before this step.
    private func curves(before step: UUID) -> [(id: UUID, name: String)] {
        store.project.features.prefix { $0.id != step }.compactMap { feature in
            switch feature.operation {
            case .path3D: return (feature.id, feature.title)
            case .polygon(let profile) where profile.support == nil && (profile.isPath || profile.loops.count == 1): return (feature.id, feature.title)
            default: return nil
            }
        }
    }

    /// The selected body when the step that made it can be repeated.
    private var seed: Feature? {
        store.project.features.first { $0.id == store.selected && $0.operation.repeatable }
    }

    private func startDetail(_ kind: DetailKind, all: Bool = false) {
        guard let body = bodySelection else { return }
        let face = store.face.map { $0 + 1 } ?? 0
        if kind == .rib {
            var detail = Detail(kind: kind, face: face, edge: 0)
            (detail.path, detail.second) = (openPaths(before: UUID()).last?.id, 10)
            draft = Feature(operation: .detail(body.id, detail, 2))
            return
        }
        if kind == .draft {
            var detail = Detail(kind: kind, face: face, edge: 0)
            detail.walls = body.walls(beside: face).map { Wall(face: $0) }
            draft = Feature(operation: .detail(body.id, detail, 3))
            return
        }
        var detail = Detail(kind: kind, face: all || kind.anchoring != nil ? 0 : face, edge: all ? 0 : store.edge ?? 0)
        if kind.anchoring != nil { detail.second = 2 }
        draft = Feature(operation: .detail(body.id, detail, kind == .shell ? 2 : 1))
    }

    private func transform(copy: Bool) {
        guard let body = bodySelection else { return }
        let offset = copy ? min(10000, body.dimensions.x + 5) : 0
        draft = Feature(operation: .transform(body.id, Placement(x: offset, copy: copy)))
    }

    private func combine(_ make: (UUID, UUID) -> Operation) {
        guard let base = store.selected,
              let tool = store.selectionIDs.dropFirst().first ?? store.bodies.first(where: { $0.id != base })?.id else { return }
        draft = Feature(operation: make(base, tool))
    }

    /// The body where a stopped step is getting another face or edge.
    private var repairing: Body? {
        guard let draft, let stop = store.stops[draft.id], stop.origin == nil else { return nil }
        return store.bodies.first { $0.id == draft.operation.selection?.body }
    }

    /// What the repair has chosen so far.
    private var chosen: Selection? {
        guard let draft, let selection = draft.operation.selection,
              selection != store.project.features.first(where: { $0.id == draft.id })?.operation.selection else { return nil }
        return selection
    }

    private func choose(_ body: UUID?, face: UInt32?, edge: UInt32?) {
        guard !store.busy else { return }
        guard let next = draft?.repaired(body: body, face: face, edge: edge) else { NSSound.beep(); return }
        draft = next
    }

    private func title(of id: UUID) -> String {
        let feature = store.project.features.first { $0.id == id }
        guard let index = store.bodies.firstIndex(where: { $0.id == id }) else { return feature?.title ?? "" }
        return feature?.name ?? "\(feature?.title ?? "") · \(index + 1)"
    }

    private func reveal(_ id: UUID) {
        draft = nil
        showChat = false
        showInspector = true
        showHistory = true
        sidebarTab = .history
        if let batch = store.project.features.first(where: { $0.id == id })?.batch { expanded.insert(batch.id) }
        store.selected = id
        goal = id
    }

    /// Several steps at once are shown first, to approve or cancel it.
    private func remove(_ feature: Feature) {
        let steps = store.project.removal(of: feature)
        draft = nil
        guard steps.count > 1 else { store.remove(feature.id); return }
        Task {
            do {
                let operations = try JSONDecoder().decode([AgentOperation].self, from: JSONEncoder().encode(
                    steps.map { ["type": "remove_feature", "featureId": $0.id.uuidString] }))
                let plan = try await store.proposeChat(operations, from: store.chatSnapshot).plan
                removal = (plan.id, "Eliminar " + steps.map { "«\($0.title)»" }.formatted(.list(type: .and).locale(Locale(identifier: "es"))))
            } catch { store.issue = error.localizedDescription }
        }
    }

    /// Asks before going on with a design that lacks its stopped steps.
    private func confirmStops() -> Bool {
        guard let warning = store.exportWarning else { return true }
        let alert = NSAlert()
        alert.messageText = warning
        alert.informativeText = "El resultado no incluirá lo que falta."
        alert.addButton(withTitle: "Cancelar")
        alert.addButton(withTitle: "Continuar")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private var highlighted: Set<UUID> {
        if store.featurePreview == nil, let repairing { return [repairing.id] }
        if let preview = store.featurePreview, let draft {
            let previous = Set(store.bodies.map(\.id))
            return Set(preview.map(\.id)).subtracting(previous).union([draft.id])
        }
        return Set(store.selectionIDs)
    }

    private var shown: [DisplayedBody] { store.preview ?? store.featurePreview ?? store.bodies }
    /// The body to repair on is in view even if it was hidden.
    private var hidden: Set<UUID> { store.hidden.subtracting(repairing.map { [$0.id] } ?? []) }
    private var visible: [DisplayedBody] { shown.filter { !hidden.contains($0.id) } }

    private var selectedStep: Feature? { store.project.features.first { $0.id == store.selected } }
    private var selection: Feature? { selectedStep.flatMap { store.suppressedBy[$0.id] == nil ? $0 : nil } }
    private var bodySelection: Body? { store.bodies.first { $0.id == store.selected } }
    private var isSketch: Bool {
        switch selection?.operation {
        case .polygon(let p): !p.isPath
        case .sketch, .ellipse: true
        default: false
        }
    }

    @ViewBuilder private func historyActions(_ feature: Feature) -> some View {
        let id = feature.id
        if let origin = store.suppressedBy[id], origin != id {
            Button("Ir a «\(title(of: origin))»") { reveal(origin) }
        } else {
            Button(feature.suppressed == true ? "Reactivar" : "Suprimir") {
                store.toggleSuppression(id) { affected in
                    let alert = NSAlert()
                    alert.messageText = "¿Suprimir «\(feature.title)»?"
                    alert.informativeText = "También se desactivarán estos pasos dependientes:\n" +
                        affected.map { "• " + $0.title }.joined(separator: "\n")
                    alert.addButton(withTitle: "Cancelar")
                    alert.addButton(withTitle: "Suprimir")
                    return alert.runModal() == .alertSecondButtonReturn
                }
            }
        }
        Divider()
        Button("Subir un paso") { store.moveStep(id, up: true) }
            .disabled(store.project.features.first?.id == id)
        Button("Bajar un paso") { store.moveStep(id, up: false) }
            .disabled(store.project.features.last?.id == id)
    }

    private var workspace: some View {
        HSplitView {
            if showHistory {
                Sidebar(store: store, tab: $sidebarTab, onSelect: { draft = nil }) {
                    ScrollViewReader { list in
                        List(selection: Binding(get: { Set(store.selectionIDs) }, set: { ids in draft = nil; store.select(ids) })) {
                            Section("Historial") {
                                ForEach(HistoryRow.rows(store.project.features, bodies: Set(store.bodies.map(\.id)), expanded: expanded)) { row in
                                    switch row {
                                    case .batch(let batch, let count):
                                        BatchHeader(title: batch.title, count: count,
                                                    stopped: store.project.features.filter { $0.batch?.id == batch.id && store.stops[$0.id] != nil }.count,
                                                    open: expanded.contains(batch.id)) {
                                            expanded.formSymmetricDifference([batch.id])
                                        }
                                        .selectionDisabled()
                                    case .step(let feature, let grouped):
                                        let stop = store.stops[feature.id]
                                        let cause = store.suppressedBy[feature.id]
                                        StepLabel(title: title(of: feature.id),
                                                  icon: store.bodies.contains { $0.id == feature.id } ? "cube" : "square.stack",
                                                  stop: stop, origin: stop?.origin.map(title),
                                                  suppression: cause.map { $0 == feature.id ? "Suprimido" : "Depende de «\(title(of: $0))»" })
                                        .contextMenu {
                                            historyActions(feature)
                                                .disabled(store.busy || store.hasProposal || draft != nil)
                                        }
                                        .help(stop?.message ?? feature.kind)
                                        .padding(.leading, grouped ? 14 : 0)
                                        .tag(feature.id)
                                    }
                                }
                            }
                        }
                        .task(id: goal) {
                            if let goal { list.scrollTo(goal) }
                            goal = nil
                        }
                    }
                }
                .frame(minWidth: 155, idealWidth: 195, maxWidth: 260)
            }
            VStack(spacing: 0) {
                Viewport(bodies: shown, revision: store.meshRevision,
                         showAxes: showAxes && draft == nil && !store.busy && store.preview == nil && store.featurePreview == nil,
                         onTranslate: { id, shift in
                    guard !store.busy, store.selected == id, store.selectionIDs.count == 1 else { return }
                    let placement = Placement(x: shift.x,y: shift.y,z: shift.z)
                    let feature = Feature(operation: .transform(id,placement))
                    draft = feature
                    store.previewFeature(feature)
                }, onPress: { id, face, distance in
                    guard !store.busy, repairing == nil, store.preview == nil, store.featurePreview == nil else { return }
                    store.selected = id
                    store.face = face
                    let feature = Feature(operation: .press(id,face+1,distance))
                    draft = feature
                    store.previewFeature(feature)
                }, onContext: { id, face, action in
                    guard !store.busy, store.preview == nil, store.featurePreview == nil else { return }
                    let targets = store.selectionIDs.contains(id) ? Set(store.selectionIDs) : [id]
                    switch action {
                    case .hide: store.setHidden(targets, true); return
                    case .isolate: store.isolate(targets); return
                    case .showAll: store.setHidden(store.hidden, false); return
                    default: break
                    }
                    guard repairing == nil else { return }
                    store.selected = id
                    store.face = face
                    switch action {
                    case .press: if let face { draft = Feature(operation: .press(id,face+1,2)) }
                    case .sketch: if let face { openProfile(Feature(operation: .polygon(PolygonSketch(support: SketchSupport(body: id,face: face+1))))) }
                    case .shell: startDetail(.shell)
                    case .round: startDetail(.fillet)
                    case .move: transform(copy: false)
                    case .copy: transform(copy: true)
                    case .hide, .isolate, .showAll: break
                    }
                }, selected: highlighted, showEdges: showEdges, showDimensions: showDimensions, changeView: orient,
                         face: store.featurePreview != nil ? nil : repairing == nil ? store.face : chosen.flatMap { $0.face == 0 ? nil : $0.face - 1 },
                         edge: store.featurePreview != nil ? nil : repairing == nil ? store.edge : chosen?.edge, camera: camera, cameraAction: cameraAction, showGrid: showGrid,
                         hidden: hidden, section: section?.placed(visible), marks: store.marks) { id, face, edge, extend in
                    guard store.preview == nil, store.featurePreview == nil else { return }
                    if let draft, case .detail(let input, let detail, _) = draft.operation, detail.kind == .draft {
                        if let face, id == input || id == draft.id { wallClick = FaceClick(face: face + 1, count: (wallClick?.count ?? 0) + 1) }
                        return
                    }
                    if repairing != nil {
                        if let id { choose(id, face: face.map { $0 + 1 }, edge: edge) }
                        return
                    }
                    draft = nil
                    if extend, let id {
                        store.select(Set(store.selectionIDs).symmetricDifference([id]))
                    } else {
                        store.selected = id
                        store.face = face
                        store.edge = edge
                    }
                }
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(camera == "Ajustar" ? "Vista 3D" : camera).foregroundStyle(.white.opacity(0.8))
                        if !store.hidden.isEmpty {
                            Button { store.setHidden(store.hidden, false) } label: {
                                Label((store.hidden.count == 1 ? "1 cuerpo oculto" : "\(store.hidden.count) cuerpos ocultos") + " · Mostrar todo",
                                      systemImage: "eye.slash")
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(.white.opacity(0.18), in: Capsule())
                            }
                            .buttonStyle(.plain).foregroundStyle(.white)
                        }
                    }
                    .font(.caption).padding(12)
                }
                SectionBar(section: $section, bodies: visible)
                if let first = store.project.features.first(where: { store.stops[$0.id] != nil }), repairing == nil {
                    HStack {
                        Label {
                            Text(StepStop.count(store.stops.count))
                        } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true) }
                        Spacer()
                        Button(store.stops.count == 1 ? "Ver" : "Ver el primero") { reveal(first.id) }
                            .accessibilityLabel("Ver el paso detenido «\(first.title)»")
                    }
                    .padding(10)
                }
                if let id = store.pendingAgentPlan {
                    HStack {
                        if let preview = store.preview {
                            Text("Propuesta MCP · " + preview.map {
                                $0.volume.formatted(.number.precision(.fractionLength(0...2))) + " mm³"
                            }.joined(separator: " / "))
                        } else if let plan = store.session?.plans[id],
                                  let index = store.bodies.firstIndex(where: { $0.id == plan.bodyId }) {
                            Text("Exportar cuerpo \(index + 1) a \(plan.format?.uppercased() ?? "") · MCP")
                        }
                        Spacer()
                        Button("Cancelar") { store.resolveAgent(approve: false) }
                        Button("Aprobar…") { store.resolveAgent(approve: true) }
                            .disabled(store.busy)
                    }
                    .padding(10)
                }
                if let plan = store.chatPlan {
                    HStack {
                        Text(removal?.plan == plan.id ? removal!.title : "Propuesta del asistente")
                        Spacer()
                        Button("Cancelar") { store.resolveChat(plan.id, approve: false) }
                        Button("Aplicar") { store.resolveChat(plan.id, approve: true) }
                            .disabled(store.busy)
                    }
                    .padding(10)
                }
                if store.featurePreview != nil {
                    HStack {
                        Text("Vista previa")
                        Spacer()
                        Button("Ocultar") { store.clearFeaturePreview() }
                    }
                    .padding(10)
                }
                Divider()
                HStack {
                    Text("mm")
                    Spacer()
                    if store.busy { ProgressView().controlSize(.small); Text("Calculando…") }
                    else if store.selectionIDs.count > 1 { Text("\(store.selectionIDs.count) seleccionados") }
                    else { Text(store.bodies.count == 1 ? "1 cuerpo" : "\(store.bodies.count) cuerpos") }
                }
                .font(.caption).foregroundStyle(.secondary).padding(8)
            }
            .frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
            // An unfinished edit needs the inspector; the chat comes back when it closes.
            if showChat && draft == nil { ChatView(session: chat) }
            else if showInspector { inspector }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            tools.background(.bar)
            Divider()
            workspace
        }
        .frame(minWidth: 790, minHeight: 460)
        .navigationTitle((store.location?.deletingPathExtension().lastPathComponent ?? "Pieza sin título")
                         + store.project.configurationSuffix + (store.dirty ? " •" : ""))
        .sheet(item:$partsReport) { report in PartsSheet(report:report) }
        .sheet(isPresented: $editingConfigurations) { ConfigurationEditor(store: store) }
        .sheet(isPresented: $editingVariables) { VariableEditor(store: store) }
        .sheet(isPresented: $drawing) {
            if let body = bodySelection {
                DrawingSheet(project: store.project, part: body,
                             title: (store.location?.deletingPathExtension().lastPathComponent ?? "Pieza sin título") + store.project.configurationSuffix)
            }
        }
        .metalSheet(isPresented: $simulating) {
            Simulation(bodies: store.bodies)
        }
        .metalSheet(isPresented: $exploding) {
            ExplodedView(bodies: store.bodies, selected: Set(store.selectionIDs))
        }
        .metalSheet(isPresented: $surfacing) { SurfacePreview() }
        .sheet(isPresented: $milling) {
            if case .bend(let bend) = selection?.operation { ToolpathPreview(bend: bend) }
        }
        .sheet(isPresented: $analyzingBar) {
            if let feature = selection, let part = bodySelection {
                BarAnalysisView(feature: feature, material: part.material)
            }
        }
        .sheet(item: $polygonEditor) { feature in
            if case .polygon(let profile) = feature.operation {
                PolygonEditor(store: store, feature: feature, profile: profile, triangles: faceTriangles)
            } else if case .path3D(let path) = feature.operation {
                // The preview starts with the radius of a sweep that already follows this path.
                let radius = store.project.features.lazy.compactMap {
                    if case .sweep(feature.id, let radius) = $0.operation { radius } else { nil }
                }.first
                Path3DEditor(store: store, path: path, radius: radius ?? 2) { next, done in
                    var result = feature
                    result.operation = .path3D(next)
                    store.apply(result, onCommit: done)
                }
            }
        }
        .onChange(of: store.revision) { _, _ in draft = nil }
        .onChange(of: draft?.id) { _, id in if id != nil { showInspector = true } }
        .onChange(of: store.stops) { _, stops in
            if !stops.isEmpty { AccessibilityNotification.Announcement(StepStop.count(stops.count)).post() }
        }
        .alert("Otriform", isPresented: Binding(get: { polygonEditor == nil && store.issue != nil }, set: { if !$0 { store.issue = nil } })) {
            Button("Aceptar") { store.issue = nil }
        } message: { Text(store.issue ?? "") }
    }

    private var canSimulate: Bool {
        draft == nil && !store.busy && store.featurePreview == nil && !store.hasProposal &&
            store.bodies.contains { $0.motion != nil }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if canSimulate {
                    Button("Simular mecanismo",systemImage:"play.circle") { simulating = true }
                }
                if store.selectionIDs.count > 1 && draft == nil {
                    Text("\(store.selectionIDs.count) cuerpos seleccionados").font(.headline)
                    Text("Usa Transformar o Combinar. Para restar, selecciona primero el cuerpo base.")
                        .foregroundStyle(.secondary)
                } else if draft == nil, let feature = selectedStep, let origin = store.suppressedBy[feature.id] {
                    Text(feature.title).font(.headline)
                    Label(origin == feature.id ? "Paso suprimido" : "Inactivo por «\(title(of: origin))»", systemImage: "pause.circle")
                    historyActions(feature).disabled(store.hasProposal)
                } else if let feature = draft ?? selection {
                    Text(feature.title).font(.headline)
                    if draft == nil, let body = bodySelection, case let count = store.equalPieces(body.id).count, count > 1 {
                        Label("\(count) piezas iguales", systemImage: "square.on.square").foregroundStyle(.secondary)
                    }
                    let stop = store.stops[feature.id]
                    let profile: PolygonSketch? = store.project.features.first { $0.id == feature.operation.regionSketch }.flatMap {
                        if case .polygon(let p) = $0.operation { p } else { nil }
                    }
                    let saved = store.project.features.first { $0.id == feature.id }
                    // A step stopped for its region is repaired here, without choosing a face or an edge.
                    let regionStop = stop != nil && stop?.origin == nil && needsRegion(saved?.regions, among: profile?.regionChoices ?? [])
                    if let stop {
                        let input = store.bodies.first { $0.id == feature.operation.selection?.body }
                        StopPanel(feature: feature, stop: stop, origin: stop.origin.map(title), input: input, inputName: input.map { title(of: $0.id) } ?? "",
                                  choosing: repairing != nil, canChange: !store.hasProposal,
                                  start: {
                                      store.selected = feature.id
                                      draft = store.project.features.first { $0.id == feature.id }
                                  },
                                  choose: { number in choose(input?.id, face: number, edge: number) },
                                  goToOrigin: { if let id = stop.origin { reveal(id) } },
                                  remove: { remove(feature) })
                        if stop.origin == nil, case .polygon(let p) = feature.operation, p.projections != nil {
                            Button("Reparar referencias del boceto", systemImage: "link") { openProfile(feature) }
                                .disabled(store.busy || store.hasProposal)
                        }
                    }
                    EditFields(feature: feature, sketch: profile, isNew: saved == nil, bodies: store.bodies, variables: store.project.variables,
                               canPreview: !store.hasProposal && (stop == nil || chosen != nil || regionStop),
                               canApply: stop == nil || chosen != nil || regionStop, reach: store.reach, soloStep: $store.soloStep,
                               preview: store.previewFeature,
                               invalidatePreview: { store.clearFeaturePreview(for: feature.id) },
                               findSides: store.sides, mark: { store.marks = $0 },
                               click: wallClick,
                               paths: openPaths(before: feature.id),
                               curves: curves(before: feature.id), sectionSketches: sectionSketches(before: feature.id),
                               routes: routeSketches(before: feature.id),
                               drawn: Dictionary(store.project.features.map { ($0.id, $0.operation) }, uniquingKeysWith: { $1 })) { edited in
                        switch edited.operation {
                        case .polygon, .path3D: openProfile(edited)
                        default: store.apply(edited) { draft = nil }
                        }
                    }
                    .id(EditorIdentity(feature: feature.id, revision: store.revision, repairing: repairing != nil))
                    .disabled(stop != nil && repairing == nil && !regionStop)
                    // The sketch may be right as it is, only on another face.
                    if stop != nil, chosen != nil, case .polygon = feature.operation {
                        Button("Aplicar") { store.apply(feature) { draft = nil } }.keyboardShortcut(.defaultAction)
                    }
                    if draft != nil { Button("Cancelar") { draft = nil }.keyboardShortcut(repairing == nil ? nil : .cancelAction) }
                    if let body = bodySelection, draft == nil {
                        Divider()
                        Text("Mediciones").font(.headline)
                        Text(body.dimensions.indices.map {
                            body.dimensions[$0].formatted(.number.precision(.fractionLength(0...3)))
                        }.joined(separator: " × ") + " mm")
                        Text(body.volume.formatted(.number.precision(.fractionLength(0...3))) + " mm³")
                        if let face = store.face { Text("Cara \(face + 1)") }
                        if let edge = store.edge { Text("Arista \(edge)") }
                        Text("Arrastra una flecha para mover. ⇧ ajusta a 1 mm. Clic derecho para operaciones de cara. ⇧⌥ + arrastre vertical para extruir. ⌥ + clic para elegir una arista.")
                            .font(.caption).foregroundStyle(.secondary)
                        Picker("Acabado", selection: Binding(get: { body.finish }, set: { finish in
                            var next = feature
                            next.finish = finish
                            store.apply(next)
                        })) {
                            ForEach(Finish.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        MaterialEditor(feature: feature, current: body.material) { store.apply($0) }
                            .id("material-\(feature.id)-\(store.revision)")
                        LabeledContent("Deflexión STL (mm)") {
                            TextField("Deflexión", value: $deflection, format: .number)
                                .labelsHidden().frame(width: 72)
                        }
                    }
                } else {
                    Text("Selecciona una operación o crea un sólido.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .disabled(store.busy)
            .padding(14)
        }
        .frame(minWidth: 230, idealWidth: 265, maxWidth: 340)
    }

    private var tools: some View {
        HStack(spacing: 5) {
            Menu("MCP", systemImage: "point.3.connected.trianglepath.dotted") {
                if let session = store.session {
                    Button("Copiar variables de conexión") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString("OTRIFORM_SOCKET=\(session.path)\nOTRIFORM_TOKEN=\(session.token)", forType: .string)
                    }
                    Button("Revocar sesión") { store.stopAgent() }
                } else {
                    Button("Autorizar documento actual") { store.startAgent() }
                }
                Divider()
                let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/otriform-mcp-server").path
                Button("Copiar comando para Claude Code") {
                    let quoted = "'" + helper.replacingOccurrences(of: "'", with: "'\\''") + "'"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("claude mcp add --scope user otriform -- \(quoted)", forType: .string)
                }
                .disabled(!FileManager.default.isExecutableFile(atPath: helper))
            }
            Divider().frame(height: 28)
            Button("Asistente", systemImage: "sparkles") {
                draft = nil
                showChat.toggle()
            }
            .accessibilityValue(showChat ? "Visible" : "Oculto")
            Menu("Crear", systemImage: "plus") {
                Button("Configuraciones de pieza…", systemImage: "square.stack.3d.up") { editingConfigurations = true }
                    .disabled(store.hasProposal || draft != nil)
                Button("Variables del documento…", systemImage: "function") { editingVariables = true }
                    .disabled(store.hasProposal || draft != nil)
                Divider()
                Button("Chapa plegada…") { draft = Feature(operation:.bend(SheetBend())) }
                Menu("Componentes mecánicos") {
                    Button("Rodamiento de bolas…") { draft = Feature(operation: .bearing(Bearing())) }
                    Button("Engranaje recto…") { draft = Feature(operation: .gear(SpurGear())) }
                    Divider()
                    ForEach(Fastener.allCases, id: \.self) { part in
                        Button(part.rawValue + "…") { draft = Feature(operation: .hardware(part,.m6,16)) }
                    }
                }
                Button("Caja") { draft = .init(operation: .box(60, 40, 10)) }
                Button("Cilindro") { draft = .init(operation: .cylinder(10, 10)) }
                Divider()
                sketchCommands
            }
            .disabled(store.busy)
            Menu("Boceto", systemImage: "pencil.and.ruler") {
                sketchCommands
                Divider()
                Button("Superficie NURBS (vista previa)…") { surfacing = true }
            }
            .disabled(store.busy)
            Button("Extruir", systemImage: "arrow.up.square") {
                if let selection {
                    if case .polygon(let profile) = selection.operation, profile.support != nil {
                        draft = .init(operation: .relief(selection.id,2,true))
                    } else { draft = .init(operation: .extrude(selection.id, 10)) }
                }
            }
            .disabled(!isSketch || store.busy)
            Button("Perforar", systemImage: "circle.dashed") {
                if let body = bodySelection {
                    let middle = (body.minimum + body.maximum) / 2
                    draft = .init(operation: .hole(body.id, .xy, Double(middle.x), Double(middle.y), 8))
                }
            }
            .disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
            Menu("Detalles", systemImage: "cube.transparent") {
                if store.edge != nil || store.face != nil {
                    Section(store.edge != nil ? "Arista seleccionada" : "Contorno de la cara") {
                        Button("Redondear…") { startDetail(.fillet) }
                        Button("Chaflán…") { startDetail(.chamfer) }
                        if store.edge == nil {
                            Button("Desmoldeo (cara neutra)…") { startDetail(.draft) }
                            Button("Nervadura (cara de apoyo)…") { startDetail(.rib) }
                                .disabled(openPaths(before: UUID()).isEmpty)
                        } else {
                            Button("Redondeo variable…") { startDetail(.variableFillet) }
                            Button("Chaflán de dos distancias…") { startDetail(.asymmetricChamfer) }
                        }
                    }
                }
                Button("Repetir operación (patrón)…") {
                    if let seed { draft = Feature(operation: .featurePattern(seed: seed.id, distribution: Distribution())) }
                }.disabled(seed == nil)
                Section("Todas las aristas") {
                    Button("Redondear todas…") { startDetail(.fillet, all: true) }
                    Button("Chaflán en todas…") { startDetail(.chamfer, all: true) }
                }
                Divider()
                Button("Vaciar por la cara seleccionada…") { startDetail(.shell) }
                    .disabled(store.face == nil)
            }
            .help("Detalles · Redondeo, chaflán y vaciado")
            .disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
            Menu("Transformar", systemImage: "move.3d") {
                Button("Simetría…") {
                    if let body = bodySelection { draft = Feature(operation: .mirror(body.id,.yz,0)) }
                }
                Button("Patrón de agujeros y avellanado…") {
                    if let body = bodySelection {
                        let center = (body.minimum + body.maximum)/2
                        let pattern = Drilling(u: Double(center.x),v: Double(center.y),
                                               pitchU: body.dimensions.x/2,pitchV: body.dimensions.y/2)
                        draft = Feature(operation: .drill(body.id,pattern))
                    }
                }
                Button("Mover y girar…", systemImage: "arrow.triangle.2.circlepath") { transform(copy: false) }
                Button("Duplicar…", systemImage: "plus.square.on.square") { transform(copy: true) }
            }.disabled(bodySelection == nil || store.busy)
            Menu("Combinar", systemImage: "square.on.square") {
                Button("Acoplar engranajes…") { combine { .transmission($0,$1,0) } }
                    .disabled(store.selectionIDs.count != 2 || store.bodies.filter {
                        store.selectionIDs.contains($0.id) && $0.motion?.wheel != nil
                    }.count != 2)
                Menu("Articulación") {
                    ForEach(Joint.Kind.allCases,id: \.self) { kind in
                        Button(kind.rawValue + "…") {
                            guard let base = bodySelection else { return }
                            let center = SIMD3<Double>((base.minimum + base.maximum)/2)
                            let joint = Joint(kind: kind,referenceCenter: center)
                            combine { .joint($0,$1,joint) }
                        }
                    }
                }.disabled(store.selectionIDs.count != 2)
                Button("Ensamblar por eje…") { combine { .mate($0,$1,.z,0) } }
                    .disabled(store.selectionIDs.count != 2)
                Button("Comprobar interferencia") { store.checkFit() }
                    .disabled(store.selectionIDs.count != 2)
                Divider()
                Button("Unir") { combine(Operation.fuse) }
                Button("Restar") { combine(Operation.cut) }
                Button("Intersección") { combine(Operation.common) }
            }.disabled(bodySelection == nil || store.bodies.count < 2 || store.selectionIDs.count > 2 || store.busy)
            Menu("Vista", systemImage: "eye") {
                Button("Lista de componentes y masa…") {
                    if confirmStops() { partsReport = PartsReport(project:store.project,parts:store.bodies) }
                }.disabled(store.bodies.isEmpty || store.busy)
                Button("Análisis del cuerpo seleccionado…") {
                    if let part = bodySelection, confirmStops() { partsReport = PartsReport(project:store.project,parts:[part]) }
                }.disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
                Button("Análisis de barra 1D…") { analyzingBar = true }
                    .disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
                Button("Simular mecanismo…") { simulating = true }
                    .disabled(!canSimulate)
                Button("Vista explosionada…") { exploding = true }
                    .disabled(store.bodies.isEmpty || draft != nil || store.busy || store.featurePreview != nil || store.hasProposal)
                Divider()
                VisibilityCommands(store: store)
                Toggle("Vista en corte", isOn: Binding(get: { section != nil }, set: { section = $0 ? SectionCut() : nil }))
                Divider()
                Toggle("Barra lateral", isOn: $showHistory)
                Toggle("Inspector", isOn: $showInspector)
                Divider()
                Toggle("Manipulador XYZ",isOn: $showAxes)
                Toggle("Aristas", isOn: $showEdges)
                Toggle("Cotas del cuerpo", isOn: $showDimensions)
                Toggle("Cuadrícula y ejes", isOn: $showGrid)
                Divider()
                ForEach(["Ajustar", "Isométrica", "Superior", "Inferior", "Frontal", "Posterior", "Lateral", "Izquierda"], id: \.self) { preset in
                    Button(preset) { orient(preset) }
                }
            }
            Menu("Exportar", systemImage: "square.and.arrow.up") {
                if let name = store.project.configurations?.active {
                    Text("Configuración activa · \(name)")
                    Divider()
                }
                Button("STL…") { if confirmStops() { store.export(stl: true, deflection: deflection) } }
                Button("CATIA V5 · CATPart…") { if confirmStops() { store.exportCATPart() } }
                Button("STEP…") { if confirmStops() { store.export(stl: false) } }
                Divider()
                if case .bend(let bend) = selection?.operation {
                    Button("Desarrollo de chapa · DXF de corte…") {
                        guard confirmStops() else { return }
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [UTType(filenameExtension:"dxf") ?? .data]
                        panel.nameFieldStringValue = "Desarrollo\(store.project.configurationSuffix).dxf"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do { try bend.flatDXF().write(to:url,options:.atomic) }
                        catch { store.issue = error.localizedDescription }
                    }
                    Button("Simular fresado exterior del desarrollo…") { milling = true }
                }
                Button("Plano técnico 2D · PDF y DXF…") { if confirmStops() { drawing = true } }
            }
            .disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
        }
        .labelStyle(ToolLabel())
        .buttonStyle(.plain)
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
    }

    /// Opens the editor of a sketch or of a path in space.
    private func openProfile(_ feature: Feature) {
        if case .path3D = feature.operation {
            draft = nil
            polygonEditor = feature
        }
        guard case .polygon(let profile) = feature.operation else { return }
        draft = nil
        if let support = profile.support {
            store.loadFace(support) { triangles in
                faceTriangles = triangles
                polygonEditor = feature
            }
        } else {
            faceTriangles = []
            polygonEditor = feature
        }
    }

    @ViewBuilder private var sketchCommands: some View {
        if let selection, let section = selection.operation.section {
            let matches = store.project.features.enumerated().filter {
                store.suppressedBy[$0.element.id] == nil && $0.element.id != selection.id && $0.element.operation.section?.plane == section.plane
            }
            Menu("Transición · Loft") {
                ForEach(Array(matches), id: \.element.id) { index, target in
                    Button("→ \(index+1) · \(target.title)") {
                        draft = Feature(operation: .loft(selection.id,target.id,20))
                    }
                }
            }.disabled(matches.isEmpty)
        }
        Button("Trayectoria abierta…") {
            openProfile(Feature(operation: .polygon(PolygonSketch(openPath: true))))
        }
        Button("Trayectoria 3D…") {
            openProfile(Feature(operation: .path3D(Path3DEditor.start)))
        }
        if let selection, (selection.operation.section != nil || { if case .polygon(let p) = selection.operation { !p.isPath } else { false } }()) {
            let paths = routeSketches(before: UUID())
            Menu("Barrido libre") {
                ForEach(paths) { path in
                    Button(path.name) { draft = Feature(operation: .profileSweep(section: SectionUse(sketch: selection.id), path: path.id)) }
                }
            }.disabled(paths.isEmpty)
            Menu("Transición guiada") {
                ForEach(sectionSketches(before: UUID()).filter { $0.id != selection.id }) { other in
                    Button("→ \(other.name)") {
                        draft = Feature(operation: .guidedLoft(sections: [SectionUse(sketch: selection.id), SectionUse(sketch: other.id, offset: 20)], guides: []))
                    }
                }
            }
        }
        if let selection, case .path3D = selection.operation {
            Button("Barrido circular · Sweep…") { draft = Feature(operation: .sweep(selection.id,1)) }
        }
        if let selection, case .polygon(let path) = selection.operation, path.support == nil, path.bores.isEmpty, path.isPath || path.loops.count == 1 {
            Button("Barrido circular · Sweep…") { draft = Feature(operation: .sweep(selection.id,1)) }
        }
        Button("Sobre cara seleccionada…", systemImage: "square.dashed") {
            if let body = bodySelection, let face = store.face {
                let support = SketchSupport(body: body.id,face: face+1)
                openProfile(Feature(operation: .polygon(PolygonSketch(support: support))))
            }
        }.disabled(store.face == nil || bodySelection == nil || store.selectionIDs.count != 1)
        if let selection, case .polygon(let profile) = selection.operation, !profile.isPath, profile.support == nil {
            Button("Revolución alrededor de V…") { draft = Feature(operation: .revolve(selection.id,360)) }
        }
        Button("Perfil libre…", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
            openProfile(Feature(operation: .polygon(PolygonSketch())))
        }
        Button("Rectángulo", systemImage: "rectangle") { draft = .init(operation: .sketch(.xy, false, 0, 0, 60, 40)) }
        Button("Elipse", systemImage: "oval") { draft = .init(operation: .ellipse(.xy,0,0,15,8)) }
        Button("Círculo", systemImage: "circle") { draft = .init(operation: .sketch(.xy, true, 0, 0, 10, 0)) }
    }
}

#if !OTRIFORM_TEST
@MainActor
final class AppLifecycle: NSObject, NSApplicationDelegate {
    weak var workspace: Workspace?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let workspace else { return .terminateNow }
        guard !workspace.busy, workspace.confirmDiscard() else { return .terminateCancel }
        workspace.stopAgent()
        return .terminateNow
    }
}

@main
struct OtriformApp: App {
    @StateObject private var workspace = Workspace()
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle

    init() {
        // The app was called Foxium: its settings move over once.
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: "chat.provider") == nil,
              let old = defaults.persistentDomain(forName: "local.foxium.cad") else { return }
        old.forEach { defaults.set($1, forKey: $0) }
    }

    var body: some Scene {
        Window("Otriform", id: "main") {
            WorkspaceView(store: workspace)
                .onAppear { lifecycle.workspace = workspace }
        }
        .defaultSize(width: 1120, height: 730)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nuevo") { workspace.new() }.keyboardShortcut("n")
                Button("Abrir…") { workspace.open() }.keyboardShortcut("o")
                Button("Abrir ejemplo de transmisión") { workspace.openTransmissionExample() }
                Button("Importar STEP…") { workspace.importSTEP() }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Guardar") { workspace.save() }.keyboardShortcut("s")
                Button("Guardar como…") { workspace.save(asNew: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                VisibilityCommands(store: workspace, shortcuts: true)
                Divider()
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Deshacer") { workspace.moveHistory(back: true) }.keyboardShortcut("z").disabled(!workspace.canUndo)
                Button("Rehacer") { workspace.moveHistory(back: false) }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!workspace.canRedo)
            }
        }
    }
}
#endif

extension Workspace {
    func startAgent() {
        guard session == nil else { return }
        do {
            let newSession = try AgentSession(document: project.documentId, expires: now().addingTimeInterval(1800)) { [weak self] request in
                guard let self else { return AgentReply(error: "DOCUMENT_NOT_OPEN") }
                return await self.agentCall(request)
            }
            session = newSession
            let expiry = newSession.expires
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, expiry.timeIntervalSince(now()))) { [weak self, weak newSession] in
                if let newSession, self?.session === newSession { self?.stopAgent() }
            }
        } catch { issue = error.localizedDescription }
    }

    func stopAgent() {
        if let plan = pendingAgentPlan { finishPlan(plan, "revoked") }
        session?.stop()
        session = nil
    }

    private func finishPlan(_ id: UUID, _ status: String) {
        if let session, var plan = session.plans[id] {
            plan.status = status
            session.plans[id] = plan
            audit.append("\(Date()) \(id) rev=\(plan.revision) origin=mcp \(status)")
            Logger(subsystem: "local.otriform.cad", category: "mcp").notice(
                "plan=\(id.uuidString, privacy: .public) revision=\(plan.revision) result=\(status, privacy: .public)"
            )
            if audit.count > 100 { audit.removeFirst() }
        }
        if pendingAgentPlan == id {
            pendingAgentPlan = nil
            clearProposal()
        }
    }

    private func clearProposal() {
        candidate = nil
        candidateStops = [:]
        candidateSettings = []
        if preview != nil { preview = nil; meshRevision += 1 }
    }

    private func evaluate(_ operations: [AgentOperation], title: String? = nil) async -> Result<(Project, [Body], [UUID: StepStop]), Error> {
        let start = project
        for item in operations {
            guard let id = item.resultRef.flatMap(UUID.init), stops[id]?.cause == .ambiguous else { continue }
            guard let target = item.target.flatMap(UUID.init), target == selected,
                  let original = start.features.first(where: { $0.id == id })?.operation.selection,
                  original.body == target,
                  (original.edge == 0 ? face.map({ $0 + 1 }) == item.faceNumber && face != nil
                                      : edge == item.edgeNumber && edge != nil) else {
                return .failure(CADFailure.message("Referencia ambigua. Pide al usuario que seleccione la cara o arista en el visor."))
            }
        }
        // What worked has to go on working, and what is changed has to end up working. Anything else can wait for its repair.
        let needed = Set(start.features.map(\.id)).subtracting(stops.keys).union(operations.compactMap {
            $0.type == "set_parameter" ? $0.featureId : $0.resultRef.flatMap(UUID.init)
        })
        busy = true
        defer { busy = false }
        return await withCheckedContinuation { continuation in
            Kernel.queue.async {
                continuation.resume(returning: Result {
                    let draft = try start.applying(operations, title: title.flatMap { $0.isEmpty ? nil : $0 } ?? "Propuesta")
                    let required = needed.subtracting(StepGraph(draft).suppressedBy.keys)
                    return try Kernel.regenerate(draft, from: start, needed: required)
                })
            }
        }
    }

    private func commit(_ candidate: Project, _ output: [Body], _ stops: [UUID: StepStop]) {
        undo.append(project)
        if undo.count > 20 { undo.removeFirst() }
        redo.removeAll()
        install(candidate, output, stops, select: output.last?.id)
        dirty = true
    }

    private func settingChanges(_ operations: [AgentOperation], in draft: Project) -> [String] {
        var lines: [String] = []
        func title(_ target: String?) -> String {
            guard let target, let id = UUID(uuidString: target) else { return target ?? "" }
            return draft.features.first { $0.id == id }?.title ?? project.features.first { $0.id == id }?.title ?? target
        }
        for item in operations {
            switch item.type {
            case "set_variables": lines.append("Sustituir variables · " + (item.variables == "" ? "Vaciar tabla" : item.variables ?? ""))
            case "set_formula":
                let value = item.expression?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                lines.append("\(title(item.target)) · \(item.parameter ?? "") · " + (value.isEmpty ? "Quitar fórmula" : value))
            case "create_configuration": lines.append("Crear configuración · " + (item.name ?? ""))
            case "activate_configuration": lines.append("Activar configuración · " + (item.name ?? ""))
            case "rename_configuration": lines.append("Renombrar configuración activa · " + (item.name ?? ""))
            case "delete_configuration":
                lines.append("Eliminar configuración · " + (item.name ?? ""))
                if let name = item.replacement, !name.isEmpty { lines.append("Activar · " + name) }
            case "set_suppressed":
                lines.append((item.suppressed == true ? "Suprimir · " : "Reactivar · ") + title(item.target))
            default: break
            }
        }
        let inactive = StepGraph(draft).suppressedBy
        for feature in draft.features where inactive[feature.id] != suppressedBy[feature.id] {
            if let origin = inactive[feature.id], origin != feature.id {
                lines.append("\(feature.title) · Inactivo por «\(title(origin.uuidString))»")
            } else if inactive[feature.id] == nil, let previous = suppressedBy[feature.id], previous != feature.id {
                lines.append("Reactivar dependiente · " + feature.title)
            }
        }
        return lines
    }

    private var proposalChanges: [String] {
        guard let candidate else { return [] }
        let kept = Set(candidate.features.map(\.id))
        let removed = project.features.filter { !kept.contains($0.id) }.map { "Eliminar · \($0.title)" }
        let changes = candidate.features.filter { feature in
            guard let old = project.features.first(where: { $0.id == feature.id }) else { return true }
            var operation = feature.operation
            // The same face or edge may just have another number now.
            if let before = old.operation.selection, before.isPinned, let after = operation.selection,
               (before.faceReference, before.edgeReference, before.anchor) == (after.faceReference, after.edgeReference, after.anchor),
               before.walls?.map(\.reference) == after.walls?.map(\.reference) {
                operation.selection?.walls = before.walls
                operation.selection?.face = before.face
                operation.selection?.edge = before.edge
                operation.selection?.anchorNumber = before.anchorNumber
            }
            return old.operation != operation || old.material != feature.material || old.finish != feature.finish || old.name != feature.name || old.component != feature.component
        }.map { feature in
            let values = feature.agentView.parameters.sorted { $0.key < $1.key }
                .map { "\($0.key) = \($0.value.formatted(.number.grouping(.never).precision(.fractionLength(0...3))))" }
            return ([feature.title] + (feature.name == nil ? [] : [feature.kind]) + (values.isEmpty ? [] : [values.joined(separator: ", ")])
                    + [feature.material?.name, feature.finish?.rawValue, feature.component].compactMap { $0 }).joined(separator: " · ")
        }
        return candidateSettings + removed + changes
    }

    var chatSnapshot: ChatSnapshot {
        ChatSnapshot(document: project.documentId, revision: revision)
    }

    /// Checks the operations and shows the result in the viewport. Returns the changes as readable lines.
    func proposeChat(_ operations: [AgentOperation], title: String? = nil, from snapshot: ChatSnapshot) async throws -> (plan: ChatPlan, changes: [String]) {
        guard (1...OperationCatalog.maxOperations).contains(operations.count) else {
            throw CADFailure.message("Una propuesta admite entre 1 y \(OperationCatalog.maxOperations) operaciones.")
        }
        let stale = CADFailure.message("La pieza cambió mientras se preparaba la respuesta. Vuelve a pedirlo.")
        guard snapshot == chatSnapshot else { throw stale }
        guard !hasProposal, !busy else {
            throw CADFailure.message("Hay otra propuesta o un cálculo en curso. Resuélvelo y vuelve a pedirlo.")
        }
        let result = await evaluate(operations, title: title)
        try Task.checkCancellation()
        guard snapshot == chatSnapshot, !hasProposal else { throw stale }
        let (draft, output, stops) = try result.get()
        let plan = ChatPlan(id: UUID(), revision: revision, expires: now().addingTimeInterval(120))
        clearFeaturePreview()
        candidate = draft
        candidateStops = stops
        candidateSettings = settingChanges(operations, in: draft)
        preview = output
        meshRevision += 1
        chatPlan = plan
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            if self?.chatPlan == plan { self?.finishChatPlan(.expired) }
        }
        return (plan, proposalChanges)
    }

    func resolveChat(_ id: UUID, approve: Bool) {
        guard let plan = chatPlan, plan.id == id else { return }
        guard approve else { finishChatPlan(.discarded); return }
        guard !busy else { return }
        guard now() < plan.expires else { finishChatPlan(.expired); return }
        guard plan.revision == revision, let candidate, let preview else { finishChatPlan(.stale); return }
        let stops = candidateStops
        finishChatPlan(.applied)
        commit(candidate, preview, stops)
    }

    private func finishChatPlan(_ status: ChatPlan.Status) {
        guard let plan = chatPlan else { return }
        chatPlan = nil
        clearProposal()
        onChatPlanEnd?(plan.id, status)
    }

    func resolveAgent(approve: Bool) {
        guard let id = pendingAgentPlan, let session, let plan = session.plans[id] else { return }
        guard approve else { finishPlan(id, "discarded"); return }
        guard !busy else { return }
        guard now() < session.expires else { stopAgent(); return }
        guard plan.revision == revision, now() < plan.expires else {
            finishPlan(id, "expired")
            return
        }
        if candidate != nil, preview != nil {
            let alert = NSAlert()
            alert.messageText = "¿Aplicar la propuesta MCP?"
            alert.informativeText = proposalChanges.joined(separator: "\n")
            alert.addButton(withTitle: "Aplicar")
            alert.addButton(withTitle: "Volver")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            commitLocallyApprovedPlan(id)
        } else if plan.tool == "propose_export" {
            let destination = exportDestination(ext: plan.format == "stl" ? "stl" : "step")
            commitLocallyApprovedPlan(id, destination: destination)
        }
    }

    func commitLocallyApprovedPlan(_ id: UUID, destination: URL? = nil) {
        guard let session, let plan = session.plans[id], pendingAgentPlan == id, !busy else { return }
        guard now() < session.expires else { stopAgent(); return }
        guard now() < plan.expires else { finishPlan(id, "expired"); return }
        guard revision == plan.revision else { finishPlan(id, "stale_revision"); return }
        if plan.tool == "propose_export", let body = plan.bodyId {
            guard let destination else { finishPlan(id, "discarded"); return }
            finishPlan(id, "exporting")
            export(to: destination, body: body, stl: plan.format == "stl") { [weak self] success in
                guard let self, self.session === session else { return }
                self.finishPlan(id, success ? "applied" : "error")
            }
            return
        }
        guard let candidate, let preview else { return }
        let stops = candidateStops
        finishPlan(id, "applied")
        commit(candidate, preview, stops)
    }

    func agentCall(_ request: AgentRequest) async -> AgentReply {
        if let session, now() >= session.expires { stopAgent() }
        guard let session, session.token == request.token,
              session.document == project.documentId,
              request.documentId == project.documentId || (request.tool == "get_document_summary" && request.documentId == nil)
        else { return AgentReply(error: "NOT_AUTHORIZED") }
        guard session.calls < 200 else { return AgentReply(error: "LIMIT_EXCEEDED") }
        session.calls += 1
        if let id = pendingAgentPlan, let plan = session.plans[id], now() >= plan.expires {
            finishPlan(id, "expired")
        }

        switch request.tool {
        case "get_document_summary":
            return AgentReply(documentId: project.documentId, revision: revision, units: project.units,
                              bodyIds: bodies.map(\.id), features: project.features.map(\.agentView),
                              selectedBodyId: bodies.first { $0.id == selected }?.id,
                              faceNumber: face.map { $0 + 1 }, edgeNumber: edge, state: chatContext)
        case "list_features":
            return AgentReply(revision: revision, features: project.features.map(\.agentView), state: chatContext)
        case "get_measurements", "validate_geometry":
            guard let body = bodies.first(where: { $0.id == request.bodyId }) else {
                return AgentReply(error: "INVALID_ARGUMENT")
            }
            return AgentReply(units: "mm", measurements: [AgentMeasurement(body)])
        case "analyze_printability":
            guard let body = bodies.first(where: { $0.id == request.bodyId }),
                  let volume = request.buildVolumeMm, volume.count == 3,
                  volume.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 10000 }) else {
                return AgentReply(error: "INVALID_ARGUMENT")
            }
            let fits = (0..<3).allSatisfy { body.dimensions[$0] <= volume[$0] }
            let measuredRevision = revision
            let closed: Bool = await withCheckedContinuation { continuation in
                Kernel.queue.async { continuation.resume(returning: body.isClosedMesh()) }
            }
            guard self.session === session, now() < session.expires else { return AgentReply(error: "NOT_AUTHORIZED") }
            guard revision == measuredRevision else { return AgentReply(error: "STALE_REVISION") }
            return AgentReply(units: "mm", measurements: [AgentMeasurement(body)],
                              warnings: ["Envolvente en la orientación actual y cierre de la malla visual."],
                              meshClosed: closed, fitsBuildVolume: fits)
        case "get_plan_status", "discard_plan":
            guard let id = request.planId, let plan = session.plans[id] else { return AgentReply(error: "INVALID_ARGUMENT") }
            if request.tool == "discard_plan", pendingAgentPlan == id, !busy { finishPlan(id, "discarded") }
            return AgentReply(planId: id, status: session.plans[id]?.status ?? plan.status)
        case "propose_design", "propose_export":
            guard let key = request.requestId, !key.isEmpty, key.count <= 64,
                  let base = request.baseRevision else { return AgentReply(error: "INVALID_ARGUMENT") }
            let operations = request.operations ?? []
            let signature = operations
            if let repeated = session.plans.values.first(where: { $0.requestId == key }) {
                guard repeated.tool == request.tool, repeated.operations == signature,
                      repeated.revision == base, repeated.bodyId == request.bodyId, repeated.format == request.format else { return AgentReply(error: "REQUEST_CONFLICT") }
                return AgentReply(planId: repeated.id, status: repeated.status)
            }
            guard base == revision else { return AgentReply(error: "STALE_REVISION") }
            guard !hasProposal, !busy else { return AgentReply(error: "BUSY") }
            let id = UUID()
            let expiration = now().addingTimeInterval(120)
            if request.tool == "propose_design" {
                guard (1...OperationCatalog.maxOperations).contains(operations.count) else { return AgentReply(error: "LIMIT_EXCEEDED") }
                do {
                    let result = await evaluate(operations)
                    guard self.session === session, revision == base, !hasProposal, now() < session.expires, now() < expiration else {
                        return AgentReply(error: "STALE_OR_EXPIRED")
                    }
                    let (draft, output, stops) = try result.get()
                    preview = output
                    candidate = draft
                    candidateStops = stops
                    candidateSettings = settingChanges(operations, in: draft)
                    meshRevision += 1
                } catch {
                    return AgentReply(error: "INVALID_GEOMETRY · \(error.localizedDescription)")
                }
            } else {
                guard operations.isEmpty, let body = request.bodyId, bodies.contains(where: { $0.id == body }),
                      let format = request.format, ["step", "stl"].contains(format) else {
                    return AgentReply(error: "INVALID_ARGUMENT")
                }
                if let exportWarning { return AgentReply(error: "STOPPED_STEPS · \(exportWarning) Repáralos antes de exportar.") }
            }
            session.plans[id] = .init(id: id, requestId: key, revision: base, operations: signature,
                                      tool: request.tool, bodyId: request.bodyId, format: request.format, expires: expiration, status: "pending_approval")
            clearFeaturePreview()
            pendingAgentPlan = id
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, expiration.timeIntervalSince(now()))) { [weak self] in
                if self?.pendingAgentPlan == id { self?.finishPlan(id, "expired") }
            }
            return AgentReply(revision: revision, units: "mm", measurements: preview?.map(AgentMeasurement.init),
                              planId: id, status: "pending_approval")
        default:
            return AgentReply(error: "UNSUPPORTED_OPERATION")
        }
    }
}
