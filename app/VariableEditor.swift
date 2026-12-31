import SwiftUI

struct VariableEditor: View {
    @ObservedObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var source: String
    @State private var failure: String?

    init(store: Workspace) {
        self.store = store
        _source = State(initialValue: store.project.variables ?? "")
    }

    var body: some View {
        let parsed = Result { try Variables(source) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Variables del documento" + store.project.configurationSuffix).font(.title2.bold())
            Text("Una por línea. Usa los nombres en las medidas del inspector.")
            HStack(alignment: .top, spacing: 16) {
                TextEditor(text: $source)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.4)))
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        switch parsed {
                        case .success(let variables):
                            if variables.values.isEmpty {
                                Text("Ejemplo\n\nancho = 60 mm\nlargo = ancho / 1,5\ngiro = 45°").foregroundStyle(.secondary)
                            }
                            ForEach(variables.values.keys.sorted(), id: \.self) { name in
                                if let result = variables.values[name] {
                                    LabeledContent(name, value: result.value.formatted() + result.unit.rawValue)
                                }
                            }
                        case .failure(let error):
                            Text(error.localizedDescription).foregroundStyle(.red)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(width: 215)
            }
            Text("Unidades mm y ° · Funciones abs, sqrt, sin, cos y tan · Los ángulos se expresan en grados.")
                .font(.caption).foregroundStyle(.secondary)
            if let failure { Text(failure).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aplicar") {
                    store.setVariables(source) { error in
                        if let error { failure = error } else { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled((try? parsed.get()) == nil || source == (store.project.variables ?? "") || store.hasProposal)
            }
        }
        .onChange(of: source) { failure = nil }
        .disabled(store.busy)
        .interactiveDismissDisabled(store.busy)
        .padding(20)
        .frame(width: 590, height: 390)
    }
}
