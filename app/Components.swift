import SwiftUI

/// A row of the component tree: a folder, the copies of one body, or a body.
struct PartNode: Identifiable, Equatable {
    enum Kind { case folder, copies, body }
    let id: String
    let kind: Kind
    let title: String
    /// The folder itself, or the one the row sits in. Empty at the top level.
    let path: String
    let bodies: [UUID]
    var children: [PartNode] = []

    /// This row and everything under it.
    var all: [PartNode] { [self] + children.flatMap(\.all) }
    var pieces: String { bodies.count == 1 ? "1 pieza" : "\(bodies.count) piezas" }

    /// A name for a body or one folder, or nil when it cannot be used.
    static func name(_ text: String) -> String? {
        let name = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name.isEmpty || name.count > 60 || name.contains("/") ? nil : name
    }

    static func join(_ parent: String, _ name: String) -> String { parent.isEmpty ? name : parent + "/" + name }

    static func split(_ path: String) -> [String] {
        // shortcut: levels past 16 collapse into the last one, so a damaged file cannot nest without end
        path.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(16).map { $0 }
    }

    /// The parts of the design as folders, copies gathered under one row, and bodies, in the order they were made.
    static func tree(_ project: Project, bodies: [UUID]) -> [PartNode] {
        let features = Dictionary(project.features.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let originals = project.originals, folders = project.folders
        // A later edit usually has no name of its own, so it keeps the one of the body it edits.
        let names: [UUID: String] = project.features.reduce(into: [:]) { names, feature in
            names[feature.id] = feature.name ?? feature.operation.base.flatMap { names[$0] }
        }
        let uses = Dictionary(grouping: bodies.compactMap { names[$0] }, by: { $0 }).mapValues(\.count)
        let numbers = Dictionary(bodies.enumerated().map { ($1, $0 + 1) }, uniquingKeysWith: { $1 })

        func original(_ id: UUID) -> UUID { originals[id] ?? id }
        func kind(_ id: UUID) -> String { features[original(id)]?.kind ?? "Cuerpo" }
        func leaf(_ id: UUID, in path: String) -> PartNode {
            var title = names[id] ?? kind(id)
            if features[id]?.name == nil, names[id] == nil || uses[title] != 1 { title += " · \(numbers[id] ?? 0)" }
            return PartNode(id: id.uuidString, kind: .body, title: title, path: path, bodies: [id])
        }
        func nodes(_ items: [(id: UUID, rest: ArraySlice<String>)], in path: String) -> [PartNode] {
            func key(_ item: (id: UUID, rest: ArraySlice<String>)) -> String {
                item.rest.first.map { join(path, $0) + "/" } ?? path + "//" + original(item.id).uuidString
            }
            let groups = Dictionary(grouping: items, by: key)
            var seen: Set<String> = []
            return items.compactMap { item in
                let key = key(item), members = groups[key] ?? [], ids = members.map(\.id)
                guard seen.insert(key).inserted else { return nil }
                if let name = item.rest.first {
                    let folder = join(path, name)
                    return PartNode(id: key, kind: .folder, title: name, path: folder, bodies: ids,
                                    children: nodes(members.map { ($0.id, $0.rest.dropFirst()) }, in: folder))
                }
                if ids.count == 1 { return leaf(item.id, in: path) }
                return PartNode(id: key, kind: .copies, title: shared(ids.compactMap { names[$0] }) ?? kind(item.id),
                                path: path, bodies: ids, children: ids.map { leaf($0, in: path) })
            }
        }
        return nodes(bodies.map { ($0, split(folders[$0] ?? "")[...]) }, in: "")
    }

    /// «Motor» for «Motor», «Motor 2»… and also for «Motor 1», «Motor 2»…
    private static func shared(_ names: [String]) -> String? {
        guard let first = names.first else { return nil }
        if names.dropFirst().contains(where: { $0 == first || $0.hasPrefix(first + " ") }) { return first }
        return first.replacing(#/ \d+$/#, with: "")
    }
}

extension Project {
    /// The folder a feature shows in: its component, that of its base, or the proposal it came with.
    private func folder(of feature: Feature, _ earlier: [UUID: String]) -> String {
        if let path = feature.component { return PartNode.split(path).joined(separator: "/") }
        return feature.operation.base.flatMap { earlier[$0] }
            ?? feature.batch.map { PartNode.split($0.title.replacingOccurrences(of: "/", with: "-")).joined() } ?? ""
    }

    /// `components` for every feature, with the title of the batch where nobody chose one.
    var folders: [UUID: String] {
        features.reduce(into: [:]) { $0[$1.id] = folder(of: $1, $0) }
    }

    /// Writes a path only where inheritance would not give it, so what was built on a moved body stays where it was.
    private mutating func place(_ target: (UUID, String) -> String) {
        let before = folders
        var after: [UUID: String] = [:]
        for i in features.indices {
            let id = features[i].id, path = target(id, before[id] ?? "")
            // An empty path keeps a body at the top level when its base or its batch has a folder.
            if folder(of: features[i], after) != path { features[i].component = path }
            after[id] = path
        }
    }

    private mutating func relocate(_ old: String, to new: String) {
        place { _, path in
            path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
        }
    }

    mutating func rename(_ node: PartNode, to name: String) {
        if node.kind == .folder {
            relocate(node.path, to: PartNode.join(PartNode.split(node.path).dropLast().joined(separator: "/"), name))
            return
        }
        for (n, id) in node.bodies.enumerated() {
            guard let i = features.firstIndex(where: { $0.id == id }) else { continue }
            features[i].name = n == 0 ? name : "\(name) \(n + 1)"
        }
    }

    /// Folders go in whole, keeping what they hold.
    mutating func move(_ nodes: [PartNode], to path: String) {
        for node in nodes where node.kind == .folder {
            relocate(node.path, to: PartNode.join(path, node.title))
        }
        let ids = Set(nodes.filter { $0.kind != .folder }.flatMap(\.bodies))
        place { ids.contains($0) ? path : $1 }
    }
}

enum SidebarTab { case components, history }

/// The component tree and the history, one at a time.
struct Sidebar<History: View>: View {
    @ObservedObject var store: Workspace
    @Binding var tab: SidebarTab?
    let onSelect: () -> Void
    @ViewBuilder let history: History

    var body: some View {
        // Without folders the tree is a flat list that lacks the sketches, so the history says more.
        let current = tab ?? (store.project.folders.values.contains { !$0.isEmpty } ? .components : .history)
        VStack(spacing: 0) {
            Picker("Barra lateral", selection: Binding(get: { current }, set: { tab = $0 })) {
                Text("Componentes").tag(SidebarTab.components)
                Text("Historial").tag(SidebarTab.history)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.mini).padding(6)
            if current == .components { ComponentTree(store: store, onSelect: onSelect) } else { history }
        }
    }
}

private struct ComponentTree: View {
    private enum Naming { case rename(PartNode), move([PartNode]) }

    @ObservedObject var store: Workspace
    let onSelect: () -> Void
    @State private var picked: Set<String> = []
    /// Folders start open and copies closed; these are the other way round.
    @State private var toggled: Set<String> = []
    @State private var naming: Naming?
    @State private var name = ""

    var body: some View {
        let tree = PartNode.tree(store.project, bodies: store.bodies.map(\.id)), rows = tree.flatMap(\.all)
        ScrollViewReader { scroll in
            List(selection: Binding(get: { picked }, set: { ids in
                picked = ids
                onSelect()
                store.select(bodies(ids, rows))
            })) {
                PartRows(nodes: tree, store: store, toggled: $toggled)
            }
            .contextMenu(forSelectionType: String.self) { menu(outermost(tree, $0), rows) }
            .overlay {
                if tree.isEmpty {
                    Text("Aquí aparecerán las piezas. Los bocetos están en el historial.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
            .onChange(of: store.selectionIDs, initial: true) { _, ids in
                // A folder stays picked as such; a selection made elsewhere is shown body by body.
                guard bodies(picked, rows) != Set(ids) else { return }
                picked = Set(ids.map(\.uuidString))
                for row in rows where !row.children.isEmpty && !Set(row.bodies).isDisjoint(with: ids) {
                    if row.kind == .folder { toggled.remove(row.id) } else { toggled.insert(row.id) }
                }
                if let first = ids.first { Task { scroll.scrollTo(first.uuidString) } }
            }
        }
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Nombre", text: $name)
            Button("Aceptar", action: commit).disabled(PartNode.name(name) == nil)
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Hasta 60 caracteres, sin «/».") }
    }

    private var namingTitle: String {
        if case .rename = naming { "Cambiar nombre" } else { "Nuevo componente" }
    }

    private func commit() {
        guard let name = PartNode.name(name), let naming else { return }
        store.organize {
            switch naming {
            case .rename(let node): $0.rename(node, to: name)
            case .move(let nodes): $0.move(nodes, to: name)
            }
        }
    }

    private func bodies(_ ids: Set<String>, _ rows: [PartNode]) -> Set<UUID> {
        Set(rows.filter { ids.contains($0.id) }.flatMap(\.bodies))
    }

    /// The chosen rows, without those already inside another chosen one.
    private func outermost(_ nodes: [PartNode], _ ids: Set<String>) -> [PartNode] {
        nodes.flatMap { ids.contains($0.id) ? [$0] : outermost($0.children, ids) }
    }

    @ViewBuilder private func menu(_ chosen: [PartNode], _ rows: [PartNode]) -> some View {
        if !chosen.isEmpty {
            Button("Aislar") { store.isolate(Set(chosen.flatMap(\.bodies))) }
        }
        Button("Mostrar todo") { store.setHidden(store.hidden, false) }.disabled(store.hidden.isEmpty)
        if !chosen.isEmpty {
            Divider()
            Group {
                Button("Cambiar nombre…") {
                    name = chosen[0].title
                    naming = .rename(chosen[0])
                }
                .disabled(chosen.count > 1)
                Menu("Mover a componente") {
                    Button("Nuevo componente…") {
                        name = ""
                        naming = .move(chosen)
                    }
                    Button("Nivel superior") { store.organize { $0.move(chosen, to: "") } }
                    Divider()
                    ForEach(rows.filter { $0.kind == .folder }) { folder in
                        Button(folder.path.replacingOccurrences(of: "/", with: " ▸ ")) {
                            store.organize { $0.move(chosen, to: folder.path) }
                        }
                        .disabled(chosen.contains { $0.kind == .folder && (folder.path + "/").hasPrefix($0.path + "/") })
                    }
                }
            }
            .disabled(store.busy || store.hasProposal)
        }
    }
}

private struct PartRows: View {
    let nodes: [PartNode]
    @ObservedObject var store: Workspace
    @Binding var toggled: Set<String>

    var body: some View {
        ForEach(nodes) { node in
            if node.children.isEmpty {
                PartRow(node: node, store: store).tag(node.id)
            } else {
                DisclosureGroup(isExpanded: Binding(get: { (node.kind == .folder) != toggled.contains(node.id) },
                                                    set: { _ in toggled.formSymmetricDifference([node.id]) })) {
                    PartRows(nodes: node.children, store: store, toggled: $toggled)
                } label: {
                    PartRow(node: node, store: store).tag(node.id)
                }
            }
        }
    }
}

private struct PartRow: View {
    let node: PartNode
    @ObservedObject var store: Workspace

    var body: some View {
        let count = store.hidden.intersection(node.bodies).count
        let shown = count == 0, gone = count == node.bodies.count
        let state = shown ? "Visible" : gone ? "Oculto" : "Parcialmente oculto"
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                // Only folders carry an icon: four levels down the narrowest sidebar has room for little more than the name.
                if node.kind == .folder { Image(systemName: "folder").frame(width: 16) }
                Text(node.title).lineLimit(1).truncationMode(.tail)
                if node.kind == .copies { Text("×\(node.bodies.count)").foregroundStyle(.secondary).fixedSize() }
                Spacer(minLength: 0)
            }
            .opacity(gone ? 0.45 : 1)
            .help(node.title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(node.title)
            .accessibilityValue(node.kind == .body ? state : "\(node.pieces), \(state)")
            Button { store.setHidden(Set(node.bodies), shown) } label: {
                Image(systemName: shown ? "eye" : gone ? "eye.slash" : "eye.half.closed")
                    .frame(width: 18, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).foregroundStyle(.secondary)
            .help(shown ? "Ocultar" : "Mostrar")
            .accessibilityLabel("Visibilidad de \(node.title)")
            .accessibilityValue(state)
        }
    }
}
