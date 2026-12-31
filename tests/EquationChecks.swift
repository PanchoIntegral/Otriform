import Foundation

@MainActor
func checkEquations() async throws {
    let vars = try Variables("""
        largo = ancho / 1,5
        ancho = 60 mm
        giro = (15 + 30)°
        radio = abs(−4.5) × 2 mm
        altura = sqrt(100) ÷ 2
        seno = sin(30 grados)
        """)
    precondition(vars.values["largo"]?.value == 40 && vars.values["largo"]?.unit == .length)
    precondition(vars.values["radio"]?.value == 9 && vars.values["altura"]?.value == 5)
    precondition(abs(vars.values["seno"]!.value - 0.5) < 1e-10)
    let rotation = try Operation.revolve(UUID(), 1).resolving(["angle": "2 * giro"], in: vars)
    guard case .revolve(_, 90) = rotation else { preconditionFailure() }

    func rejected(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("Invalid expression was accepted") }
        catch { precondition(!error.localizedDescription.isEmpty) }
    }
    for input in ["a=b\nb=a", "x=x", "a=2\na=3", "x=1/0", "a=1 mm + 2°", "x=sqrt(-1)",
                  "x=1e309", "x=1e200 * 1e200", "x=3 mm × 2 mm", "x=2°mm", "x=sin(1 mm)", "x=foo(1)",
                  "x=sin(", "x=1,2.3", "x=desconocida", "1a=5", "x=4;exit()", "x=" + String(repeating: "1", count: 513),
                  "x=" + String(repeating: "(", count: 25) + "1" + String(repeating: ")", count: 25)] {
        rejected { _ = try Variables(input) }
    }
    rejected { _ = try Operation.box(1, 1, 1).resolving(["width": "giro"], in: vars) }
    rejected { _ = try rotation.resolving(["angle": "ancho"], in: vars) }
    rejected { _ = try rotation.resolving(["radius": "5"], in: vars) }

    let store = Workspace()
    func wait() async throws {
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.issue == nil, store.issue ?? "")
    }
    func update(_ source: String, valid: Bool = true) async throws {
        var success: Bool?
        store.setVariables(source) { success = $0 == nil }
        try await wait()
        precondition(success == valid)
    }
    func check(_ x: Double, _ y: Double) {
        let body = store.bodies[0]
        precondition(abs(body.volume - x*y*10) < 0.01)
        precondition(abs(body.dimensions.x - x) < 1e-5 && abs(body.dimensions.y - y) < 1e-5)
    }
    let source = "ancho = 60\nlargo = ancho / 1,5"
    try await update(source)
    let profile = Feature(operation: .sketch(.xy, false, 0, 0, 1, 1), formulas: ["width": "ancho", "length": "largo"])
    store.apply(profile)
    try await wait()
    let extrusion = Feature(operation: .extrude(profile.id, 1), formulas: ["height": "(2+3) * 2 mm"])
    store.apply(extrusion)
    try await wait()
    check(60, 40)
    try await update("ancho = 90\nlargo = ancho / 1,5")
    check(90, 60)
    let revision = store.revision
    for invalid in ["ancho=1\nlargo=0", "ancho=2", "ancho=largo\nlargo=ancho", "ancho=90°\nlargo=2", ""] {
        try await update(invalid, valid: false)
        precondition(store.revision == revision)
        check(90, 60)
    }
    store.moveHistory(back: true)
    try await wait()
    check(60, 40)
    store.moveHistory(back: false)
    try await wait()
    check(90, 60)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    store.save(to: file)
    try await wait()
    store.new()
    store.open(from: file)
    try await wait()
    check(90, 60)
    precondition(store.project.features.first?.formulas == profile.formulas)
    try await update(source)
    check(60, 40)
    let step = try Kernel.export(store.project, body: extrusion.id, stl: false, deflection: 0.05)
    let restored = Feature(operation: .imported(try Kernel.importSTEP(step)))
    let volume = try Kernel.bodies(Project(features: [restored]))[0].volume
    precondition(abs(volume - 24000) < 0.01)
    print("Equations: variables, units, invalid input, linked dimensions, undo, reopen and STEP passed.")
}
