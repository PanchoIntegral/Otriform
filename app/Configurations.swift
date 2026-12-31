import SwiftUI

/// The active values live on Project and Feature. Only inactive variants need snapshots.
struct PartConfigurations: Codable {
    struct Variant: Codable {
        let name: String
        let variables: String?
        var suppressed: Set<UUID>
    }

    var active: String
    var others: [Variant] = []

    func validate(steps: Set<UUID>) throws {
        guard others.count < 128 else { throw CADFailure.message("Máximo 128 configuraciones.") }
        var names = Set<String>()
        for name in [active] + others.map(\.name) {
            guard !name.isEmpty, name.utf8.count <= 96, name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                  name.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/:"))) == nil else {
                throw CADFailure.message("Escribe un nombre corto sin barras ni dos puntos.")
            }
            guard names.insert(name.lowercased()).inserted else {
                throw CADFailure.message("Ya existe una configuración llamada «\(name)».")
            }
        }
        for variant in others {
            guard variant.suppressed.isSubset(of: steps), (variant.variables?.utf8.count ?? 0) <= 16384 else {
                throw CADFailure.message("Revisa las variables o los pasos de «\(variant.name)».")
            }
        }
    }
}

enum ConfigurationChange {
    case create(String)
    case rename(String)
    case activate(String)
    case delete(String, replacement: String?)
}

extension Project {
    var configurationSuffix: String { configurations.map { " · " + $0.active } ?? "" }

    /// A new shared formula must also work after switching to a different variable table.
    func checkSharedFormulas(since shown: Project) throws {
        guard let list = configurations, !list.others.isEmpty else { return }
        let old = Dictionary(shown.features.map { ($0.id, $0.formulas ?? [:]) }, uniquingKeysWith: { $1 })
        let changed = features.filter { $0.formulas != nil && $0.formulas != old[$0.id] }
        guard !changed.isEmpty else { return }
        for variant in list.others {
            do {
                let variables = try Variables(variant.variables)
                for feature in changed {
                    _ = try feature.operation.resolving(feature.formulas ?? [:], in: variables)
                }
            } catch { throw CADFailure.message("Configuración «\(variant.name)» · \(error.localizedDescription)") }
        }
    }

    func configured(_ change: ConfigurationChange) throws -> Project {
        var next = self
        var list = configurations ?? PartConfigurations(active: "")
        let missing = CADFailure.message("Elige otra configuración antes de eliminar la activa.")
        func snapshot() throws -> PartConfigurations.Variant {
            // A proposal can edit variables and switch away before regeneration.
            var current = self
            try current.resolveFormulas()
            return .init(name: list.active, variables: variables, suppressed: Set(features.filter { $0.suppressed == true }.map(\.id)))
        }
        func activate(_ name: String, keepCurrent: Bool) throws {
            guard let index = list.others.firstIndex(where: { $0.name == name }) else { throw missing }
            let target = list.others.remove(at: index)
            if keepCurrent { list.others.append(try snapshot()) }
            list.active = target.name
            next.variables = target.variables
            for i in next.features.indices {
                next.features[i].suppressed = target.suppressed.contains(next.features[i].id) ? true : nil
            }
        }
        switch change {
        case .create(let name):
            if configurations != nil { list.others.append(try snapshot()) }
            list.active = name.trimmingCharacters(in: .whitespacesAndNewlines)
        case .rename(let name):
            guard configurations != nil else { throw missing }
            list.active = name.trimmingCharacters(in: .whitespacesAndNewlines)
        case .activate(let name):
            try activate(name, keepCurrent: true)
        case .delete(let name, let replacement):
            if name == list.active {
                guard let replacement else { throw missing }
                try activate(replacement, keepCurrent: false)
            } else {
                guard let index = list.others.firstIndex(where: { $0.name == name }) else { throw missing }
                list.others.remove(at: index)
            }
        }
        try list.validate(steps: Set(features.map(\.id)))
        next.configurations = list
        next.schemaVersion = Project.currentVersion
        return next
    }
}

struct ConfigurationEditor: View {
    @ObservedObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var failure: String?
    @State private var deleting: String?
    @State private var replacement = ""

    private func apply(_ change: ConfigurationChange) {
        store.changeConfiguration(change) { error in
            failure = error
            if error == nil { name = "" }
            deleting = nil
            replacement = ""
        }
    }

    var body: some View {
        let list = store.project.configurations
        VStack(alignment: .leading, spacing: 12) {
            Text("Configuraciones de pieza").font(.title2.bold())
            Text("Cada variante conserva sus variables y sus pasos suprimidos. El historial, las fórmulas y los materiales son comunes.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let list {
                List([list.active] + list.others.map(\.name).sorted(), id: \.self) { item in
                    HStack {
                        Text(item).lineLimit(1).help(item)
                        Spacer()
                        if item == list.active {
                            Label("Activa", systemImage: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                        } else {
                            Button("Activar") { apply(.activate(item)) }
                        }
                        Button("Eliminar", systemImage: "trash", role: .destructive) { deleting = item }
                            .labelStyle(.iconOnly).disabled(list.others.isEmpty)
                    }
                    .padding(.vertical, 3)
                }.frame(height: 164)
            }
            HStack {
                TextField("Nombre de configuración", text: $name)
                if list != nil {
                    Button("Renombrar activa") { apply(.rename(name)) }.disabled(name.isEmpty)
                }
                Button(list == nil ? "Nombrar actual" : "Duplicar y activar") { apply(.create(name)) }
                    .disabled(name.isEmpty)
            }
            if let failure { Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 530)
        .padding(20)
        .disabled(store.busy || store.hasProposal)
        .interactiveDismissDisabled(store.busy)
        .sheet(isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil; replacement = "" } })) {
            if let deleting, let list {
                VStack(alignment: .leading, spacing: 16) {
                    Text("¿Eliminar «\(deleting)»?").font(.headline)
                    if deleting == list.active {
                        Picker("Activar en su lugar", selection: $replacement) {
                            Text("Selecciona una configuración").tag("")
                            ForEach(list.others.map(\.name).sorted(), id: \.self) { Text($0).tag($0) }
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Cancelar") { self.deleting = nil; replacement = "" }.keyboardShortcut(.cancelAction)
                        Button("Eliminar", role: .destructive) {
                            apply(.delete(deleting, replacement: replacement.isEmpty ? nil : replacement))
                        }.disabled(deleting == list.active && replacement.isEmpty)
                    }
                }.frame(width: 380).padding(20).disabled(store.busy).interactiveDismissDisabled(store.busy)
            }
        }
    }
}
