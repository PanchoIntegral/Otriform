import SwiftUI
import simd

extension Project {
    /// The steps whose body a sketch may project: those before it with a shape of their own.
    func projectionSources(for sketch: UUID, without missing: Set<UUID> = []) -> [Feature] {
        let inactive = StepGraph(self).suppressedBy
        return features.prefix { $0.id != sketch }.filter { step in
            switch step.operation {
            case .polygon, .sketch, .ellipse, .path3D: false
            default: inactive[step.id] == nil && !missing.contains(step.id)
            }
        }
    }

    /// One step as it was when made, even if a later one used it up. Call it in `Kernel.queue`.
    // shortcut: it leaves only the steps up to this one cached, so the next change makes the later ones again.
    func body(of step: UUID) throws -> Body? {
        guard let i = features.firstIndex(where: { $0.id == step }) else { return nil }
        var cut = self
        cut.features = Array(features[...i])
        cut.configurations = nil
        return try Kernel.bodies(cut).first { $0.id == step }
    }

    func stepTitle(_ id: UUID) -> String {
        guard let i = features.firstIndex(where: { $0.id == id }) else { return "cuerpo que ya no está" }
        return "\(i + 1). \(features[i].name ?? features[i].title)"
    }
}

/// Projects an edge or the outline of a face of an earlier body, and repairs or unlinks what was projected.
struct ProjectionPanel: View {
    @ObservedObject var store: Workspace
    let feature: UUID
    let sketch: PolygonSketch
    /// The projections that do not resolve now.
    let problems: [UUID: StepStop]
    /// The sketch as it would be, drawn before accepting it.
    @Binding var preview: PolygonSketch?
    @Binding var replacing: UUID?
    let change: ((inout PolygonSketch) throws -> Void) -> Void

    @State private var source: UUID?
    @State private var onFace = false
    @State private var number: UInt32 = 0
    @State private var numbers: (edges: [UInt32], faces: [UInt32]) = ([], [])
    @State private var message: String?
    @State private var ticket = 0
    /// The number chosen in the 3D view, until the list it belongs to is ready.
    @State private var adopted: UInt32 = 0

    private struct Request: Equatable {
        let source: UUID?, onFace: Bool, number: UInt32, replacing: UUID?, sketch: PolygonSketch
    }

    private var sources: [Feature] { store.project.projectionSources(for: feature, without: Set(store.stops.keys)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sources.isEmpty {
                Text("No hay ningún cuerpo anterior a este boceto que proyectar.").foregroundStyle(.secondary)
            } else {
                chooser
            }
            Divider()
            Text("Referencias vinculadas · \(sketch.projections?.count ?? 0)").font(.headline)
            if sketch.projections == nil { Text("Ninguna todavía.").foregroundStyle(.secondary) }
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array((sketch.projections ?? []).enumerated()), id: \.element.id) { row($1, $0 + 1) }
            }
            Text("La geometría vinculada es de solo lectura y auxiliar: admite cotas y restricciones. Los vértices sueltos no se pueden proyectar.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear(perform: adoptViewportSelection)
        .onChange(of: source, initial: true) { _, _ in loadNumbers() }
        .onChange(of: onFace) { _, _ in number = 0 }
        .onChange(of: Request(source: source, onFace: onFace, number: number, replacing: replacing, sketch: sketch),
                  initial: true) { _, request in project(request) }
        .onDisappear { ticket += 1; preview = nil; replacing = nil }
    }

    @ViewBuilder private var chooser: some View {
        if let replacing, let i = sketch.projections?.firstIndex(where: { $0.id == replacing }) {
            Text("Reasignando la referencia \(i + 1)").font(.headline)
            Button("Cancelar reasignación") { self.replacing = nil }
        }
        Picker("Qué proyectar", selection: $onFace) {
            Text("Arista").tag(false)
            Text("Contorno de cara").tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        Picker("Cuerpo", selection: $source) {
            Text("Sin elegir").tag(UUID?.none)
            ForEach(sources) { Text(store.project.stepTitle($0.id)).tag(UUID?.some($0.id)) }
        }
        Picker(onFace ? "Cara" : "Arista", selection: $number) {
            Text("Sin elegir").tag(UInt32(0))
            ForEach(onFace ? numbers.faces : numbers.edges, id: \.self) { Text("\($0)").tag($0) }
        }.disabled(source == nil)
        if let message {
            Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
        } else if preview != nil {
            Text("Vista previa en morado discontinuo sobre el dibujo.").font(.caption).foregroundStyle(.secondary)
        }
        Button(replacing != nil ? "Reasignar referencia" : onFace ? "Proyectar contorno de cara" : "Proyectar geometría",
               systemImage: "link.badge.plus") {
            guard let preview else { return }
            let lost = (sketch.constraints?.count ?? 0) - (preview.constraints?.count ?? 0)
            change { $0 = preview }
            number = 0
            replacing = nil
            AccessibilityNotification.Announcement("Referencia vinculada."
                + (lost > 0 ? " Se quitaron \(lost) restricciones de la geometría anterior." : "")).post()
        }.disabled(preview == nil)
    }

    /// What was chosen in the 3D view before opening the sketch.
    private func adoptViewportSelection() {
        guard source == nil, let selected = store.selected, sources.contains(where: { $0.id == selected }) else { return }
        source = selected
        onFace = store.edge == nil && store.face != nil
        adopted = store.edge ?? store.face.map { $0 + 1 } ?? 0
    }

    private func loadNumbers() {
        numbers = ([], [])
        number = 0
        guard let source else { return }
        let project = store.project
        Kernel.queue.async {
            let result = Result { try project.body(of: source) }
            DispatchQueue.main.async {
                guard source == self.source else { return }
                switch result {
                case .success(let body?):
                    numbers = (Set(body.outlines.map(\.face)).sorted(), Set(body.vertices.map { $0.face + 1 }).sorted())
                    if (onFace ? numbers.faces : numbers.edges).contains(adopted) { number = adopted }
                    adopted = 0
                case .success: message = "Ese paso no tiene cuerpo ahora."
                case .failure(let error): message = error.localizedDescription
                }
            }
        }
    }

    private func project(_ request: Request) {
        ticket += 1
        let asked = ticket
        preview = nil
        message = nil
        guard let source = request.source, request.number > 0 else { return }
        let project = store.project
        Kernel.queue.async {
            let result = Result {
                try project.projecting(request.onFace ? .face(request.number) : .edge(request.number), of: source,
                                       into: request.sketch, at: feature, replacing: request.replacing)
            }
            DispatchQueue.main.async {
                guard asked == ticket else { return }
                switch result {
                case .success(let next): preview = next
                case .failure(let error): message = error.localizedDescription
                }
            }
        }
    }

    @ViewBuilder private func row(_ projection: SketchProjection, _ place: Int) -> some View {
        let name = "referencia \(place)"
        VStack(alignment: .leading, spacing: 4) {
            Label("\(place). \(projection.edge == nil ? "Contorno de cara" : "Arista") de «\(store.project.stepTitle(projection.body))»",
                  systemImage: "link").foregroundStyle(.purple)
            Text(sketch.entityNames(projection).joined(separator: ", ")).font(.caption)
            if let problem = problems[projection.id] {
                Label((problem.cause == .ambiguous ? "Referencia ambigua. " : "Referencia perdida. ") + problem.message,
                      systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Reasignar") { replacing = projection.id; number = 0 }
                    .accessibilityLabel("Reasignar \(name)").disabled(sources.isEmpty)
                Button("Desvincular") {
                    if replacing == projection.id { replacing = nil }
                    change { $0.unlinkProjection(projection.id) }
                }.accessibilityLabel("Desvincular \(name)").help("Quita el vínculo y deja la geometría, que se podrá editar.")
            }
        }
    }
}

extension PolygonSketch {
    func entityNames(_ projection: SketchProjection) -> [String] {
        projection.entities.compactMap { id in
            if let h = openingIDs?.firstIndex(of: id) { return circleName(h) }
            return contours.first { contourID($0.lowerBound) == id }.map(contourName)
        }
    }
}
