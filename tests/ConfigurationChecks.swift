import Foundation

@MainActor
func checkConfigurations() async throws {
    let example = try JSONDecoder().decode(Project.self, from: Data(contentsOf: URL(fileURLWithPath: "examples/Placa-configurable.otriform")))
    let small = try Kernel.bodies(example)
    let large = try Kernel.bodies(example.configured(.activate("90 mm maciza")))
    precondition(abs(small[0].volume - 23497.35) < 0.03 && abs(large[0].volume - 36000) < 0.03)
    let store = Workspace()
    let steel = PhysicalMaterial(name: "Acero", density: 7.85)
    let plate = Feature(operation: .box(60, 40, 10), material: steel, name: "Placa", formulas: ["width": "ancho"])
    let chamfer = Feature(operation: .detail(plate.id, Detail(kind: .chamfer, face: 0, edge: 1), 1), name: "Bisel")
    let hole = Feature(operation: .hole(chamfer.id, .xy, 30, 20, 8), name: "Taladro")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    func wait() async throws {
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.issue == nil && store.stops.isEmpty, store.issue ?? "Paso detenido")
    }
    func change(_ action: ConfigurationChange, valid: Bool = true) async throws {
        let revision = store.revision
        var success: Bool?
        store.changeConfiguration(action) { success = $0 == nil }
        try await wait()
        precondition(success == valid && store.revision == revision + (valid ? 1 : 0))
    }

    let old = Project(schemaVersion: 10, features: [plate, chamfer, hole], variables: "ancho=60")
    try JSONEncoder().encode(old).write(to: file)
    store.open(from: file)
    try await wait()
    precondition(store.project.configurations == nil && store.project.configurationSuffix.isEmpty)
    let reference = store.project.features[1].operation.selection?.edgeReference
    precondition(reference != nil)
    func verify(_ wide: Bool) {
        let name = wide ? "Grande" : "Normal"
        precondition(store.project.configurations?.active == name && store.project.configurationSuffix.contains(name))
        precondition(store.project.features.map(\.id) == [plate.id, chamfer.id, hole.id])
        precondition(store.project.features[0].name == "Placa" && store.project.features[0].material == steel)
        precondition(store.project.features[1].operation.selection?.edgeReference == reference)
        precondition((store.suppressedBy[hole.id] != nil) == wide)
        precondition(store.bodies.count == 1 && store.bodies[0].material == steel)
        precondition(store.bodies[0].id == (wide ? chamfer.id : hole.id))
        precondition(abs(store.bodies[0].dimensions.x - (wide ? 90 : 60)) < 0.001)
    }
    try await change(.create(" Normal "))
    try await change(.delete("Normal", replacement: nil), valid: false)
    try await change(.create("normal"), valid: false)
    try await change(.create("a/b"), valid: false)
    try await change(.create("Copia"))
    try await change(.rename("Grande"))
    store.setVariables("ancho=90") { precondition($0 == nil) }
    try await wait()
    store.toggleSuppression(hole.id) { _ in preconditionFailure() }
    try await wait()
    verify(true)
    try await change(.activate("Normal"))
    verify(false)
    store.moveHistory(back: true)
    try await wait()
    verify(true)
    store.moveHistory(back: false)
    try await wait()
    verify(false)
    store.save(to: file)
    try await wait()
    store.new()
    store.open(from: file)
    try await wait()
    verify(false)
    let remove = try JSONDecoder().decode(AgentOperation.self, from: JSONEncoder().encode(
        ["type": "remove_feature", "featureId": hole.id.uuidString]))
    let reduced = try store.project.applying([remove])
    precondition(reduced.configurations?.others.first?.suppressed.isEmpty == true)
    var missing = store.project
    missing.variables = "ancho=60\nespesor=10"
    missing.features[0].formulas?["height"] = "espesor"
    do {
        _ = try Kernel.regenerate(missing, from: store.project)
        preconditionFailure("Accepted a shared formula missing in another configuration")
    } catch { precondition(error.localizedDescription.contains("Grande")) }
    for wide in [true, false, true] {
        try await change(.activate(wide ? "Grande" : "Normal"))
        verify(wide)
        let body = store.bodies[0]
        precondition(store.selected == body.id)
        let step = try Kernel.export(store.project, body: body.id, stl: false, deflection: 0.05)
        let restored = Feature(operation: .imported(try Kernel.importSTEP(step)))
        let solid = try Kernel.bodies(Project(features: [restored]))[0]
        precondition(abs(solid.volume - body.volume) < 0.03)
    }
    try await change(.delete("Grande", replacement: nil), valid: false)
    try await change(.delete("Grande", replacement: "Desconocida"), valid: false)
    verify(true)
    try await change(.delete("Grande", replacement: "Normal"))
    verify(false)
    precondition(store.project.configurations?.others.isEmpty == true)
    store.moveHistory(back: true)
    try await wait()
    verify(true)
    try await change(.delete("Normal", replacement: nil))
    verify(true)
    precondition(store.project.configurations?.others.isEmpty == true)
    print("Configurations: 60/90 mm, references, materials, suppression, persistence, deletion and STEP passed.")
}
