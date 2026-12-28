import Foundation

private func outline(_ nodes: [PartNode], _ depth: Int = 0) -> [String] {
    nodes.flatMap { node in
        [String(repeating: "  ", count: depth) + node.title + (node.kind == .folder ? "/" : node.kind == .copies ? " ×\(node.bodies.count)" : "")]
            + outline(node.children, depth + 1)
    }
}

@MainActor
func checkComponentTree() async throws {
    precondition(PartNode.tree(Project(), bodies: []).isEmpty)

    let body = Feature(operation: .box(60, 60, 10), name: "Fuselaje", component: "Dron/Fuselaje")
    let drilled = Feature(operation: .hole(body.id, .xy, 0, 0, 4))
    let motor = Feature(operation: .cylinder(5, 20), name: "Motor", component: " Dron // Motores ")
    let copies = (2...4).map { Feature(operation: .transform(motor.id, Placement(x: 20 * Double($0), copy: true)), name: "Motor \($0)") }
    let blades = Batch(title: "Hélices / 5 pulgadas")
    let blade = Feature(operation: .box(30, 4, 1), batch: blades)
    let twin = Feature(operation: .transform(blade.id, Placement(z: 30, copy: true)))
    let loose = Feature(operation: .box(1, 1, 1)), spare = Feature(operation: .cylinder(1, 1), component: "Motores")
    let project = Project(features: [body, drilled, motor] + copies + [blade, twin, loose, spare])
    let ids = [drilled.id, motor.id] + copies.map(\.id) + [blade.id, twin.id, loose.id, spare.id]
    let tree = PartNode.tree(project, bodies: ids)
    precondition(outline(tree) == [
        "Dron/", "  Fuselaje/", "    Fuselaje", "  Motores/", "    Motor ×4", "      Motor", "      Motor 2", "      Motor 3", "      Motor 4",
        "Hélices - 5 pulgadas/", "  Caja ×2", "    Caja · 6", "    Caja · 7", "Caja · 8", "Motores/", "  Cilindro · 9"
    ], "\(outline(tree))")
    precondition(tree[0].bodies == Array(ids.prefix(5)) && tree[0].pieces == "5 piezas")
    let rows = tree.flatMap(\.all)
    precondition(Set(rows.map(\.id)).count == rows.count)
    for (id, path) in project.components { precondition(project.folders[id] == PartNode.split(path).joined(separator: "/")) }
    func row(_ path: String, _ kind: PartNode.Kind = .folder, in project: Project) -> PartNode {
        PartNode.tree(project, bodies: ids).flatMap(\.all).first { $0.path == path && $0.kind == kind }!
    }

    // Copies left without a name share the inherited one, and a numbered original still names its group.
    var numbered = Project(features: [motor] + copies)
    numbered.features[0].name = "Motor 1"
    precondition(PartNode.tree(numbered, bodies: numbered.features.map(\.id))[0].children[0].children[0].children[0].title == "Motor 1")
    precondition(outline(PartNode.tree(numbered, bodies: numbered.features.map(\.id)))[2] == "    Motor ×4")
    for i in 1...3 { numbered.features[i].name = nil }
    precondition(outline(PartNode.tree(numbered, bodies: numbered.features.map(\.id))).suffix(3) == ["      Motor 1 · 2", "      Motor 1 · 3", "      Motor 1 · 4"])

    // «Motor» is not a prefix of «Motores», and a folder from a batch gets a real path.
    var changed = project
    changed.rename(PartNode(id: "", kind: .folder, title: "Motor", path: "Dron/Motor", bodies: []), to: "Rotor")
    precondition(changed.folders == project.folders && changed.features.map(\.component) == project.features.map(\.component))
    changed.rename(row("Dron/Motores", in: changed), to: "Rotores")
    precondition(copies.allSatisfy { changed.folders[$0.id] == "Dron/Rotores" } && changed.folders[spare.id] == "Motores")
    changed.rename(row("Hélices - 5 pulgadas", in: changed), to: "Hélices")
    precondition(changed.folders[twin.id] == "Hélices" && changed.features.first { $0.id == twin.id }!.component == nil)
    changed.rename(row("Dron", in: changed), to: "Cuadricóptero")
    precondition(changed.folders[drilled.id] == "Cuadricóptero/Fuselaje" && changed.folders[motor.id] == "Cuadricóptero/Rotores")

    // Moving one body leaves its copies where they were, even at the top level; a folder moves whole.
    changed = project
    changed.move([row("Dron/Motores", .copies, in: project).children[0]], to: "Repuestos")
    precondition(changed.folders[motor.id] == "Repuestos" && copies.allSatisfy { changed.folders[$0.id] == "Dron/Motores" })
    changed.move([row("Hélices - 5 pulgadas", in: project)], to: "Dron")
    precondition(changed.folders[twin.id] == "Dron/Hélices - 5 pulgadas")
    changed.move([row("Dron/Hélices - 5 pulgadas", .copies, in: changed)], to: "")
    precondition(changed.folders[blade.id] == "" && changed.folders[twin.id] == "")
    changed.move([row("", .copies, in: changed).children[0]], to: "Dron")
    precondition(changed.folders[blade.id] == "Dron" && changed.folders[twin.id] == "")

    precondition(PartNode.name("  Motor \n delantero ") == "Motor delantero" && PartNode.name(String(repeating: "a", count: 60)) != nil)
    for text in ["", " \n", "a/b", String(repeating: "a", count: 61)] { precondition(PartNode.name(text) == nil) }

    let store = Workspace()
    func settle() async throws {
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.issue == nil, store.issue ?? "")
    }
    for feature in [motor, copies[0], loose] { store.apply(feature); try await settle() }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    store.save(to: file); try await settle()
    store.setHidden([motor.id], true)
    store.select([copies[0].id, loose.id])
    let revision = store.revision, mesh = store.meshRevision, selection = store.selectionIDs
    let group = PartNode.tree(store.project, bodies: store.bodies.map(\.id))[0].children[0].children[0]
    store.organize { _ in }
    precondition(!store.dirty && store.revision == revision)
    store.organize { $0.rename(group.children[0], to: "Hélice") }
    precondition(store.project.features[0].name == "Hélice" && store.dirty && store.revision == revision + 1 && store.meshRevision == mesh)
    precondition(store.selectionIDs == selection && store.hidden == [motor.id])
    store.organize { $0.move([group], to: "Alas") }
    store.organize { $0.rename(group, to: "Rotor") }
    precondition(store.project.features.map(\.name) == ["Rotor", "Rotor 2", nil] && store.project.folders[copies[0].id] == "Alas")
    store.save(to: file); try await settle()
    let folders = store.project.folders
    for _ in 0..<3 { store.moveHistory(back: true); try await settle() }
    precondition(store.project.features.map(\.name) == ["Motor", "Motor 2", nil] && store.project.folders[motor.id] == "Dron/Motores")
    precondition(store.hidden == [motor.id] && store.canRedo)
    store.previewFeature(Feature(operation: .box(1, 1, 1)))
    store.organize { $0.move([group], to: "Ocupado") }
    try await settle()
    precondition(store.project.folders[motor.id] == "Dron/Motores")
    let edit = try JSONDecoder().decode([AgentOperation].self, from: Data(#"[{"type":"create_box","widthMm":1,"lengthMm":1,"heightMm":1}]"#.utf8))
    let plan = try await store.proposeChat(edit, title: "Caja", from: store.chatSnapshot).plan
    store.organize { $0.move([group], to: "Propuesta") }
    precondition(store.project.folders[motor.id] == "Dron/Motores")
    store.resolveChat(plan.id, approve: false)
    store.open(from: file); try await settle()
    precondition(store.project.folders == folders && store.project.features.map(\.name) == ["Rotor", "Rotor 2", nil])
    print("Component tree, renames, moves, undo and reopening passed.")
}
