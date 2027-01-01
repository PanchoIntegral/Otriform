import Darwin
import Foundation
import OtriformEngine

// Times of a whole regeneration, one history per process so that its peak memory means something:
//   OTRIFORM_BENCH="cadena 100" workspace-check     also «taladros 100», «ramas 100» and «archivo examples/Transmision.otriform»
// OTRIFORM_BENCH=boceto measures the sketcher instead (PerformanceBenchmark.swift).
// OTRIFORM_BENCH_ROUNDS sets the rounds, and OTRIFORM_BENCH_SHARES=0 leaves out where the time goes. OTRIFORM_BENCH_KEPT=1 only
// compares the size that the kept shapes are thought to have with what they take up.

private let environment = ProcessInfo.processInfo.environment

/// One body: a plate with a hole in every step, but for a shift every 5 steps and a chamfer on the last hole every 10.
func chain(_ count: Int) -> [Feature] {
    let plate = Feature(operation: .box(330, 170, 10))
    var features = [plate], holes = 0
    while features.count < count {
        let last = features.last!, i = features.count
        if i % 10 == 9 {
            // What picking the upper rim of the hole gives: its faces keep their names through every step.
            let rim = EdgeReference(sides: [[FaceName(step: plate.id, key: "nbox2")], [FaceName(step: last.id, key: "n3")]], parts: 1, ends: [])
            features.append(Feature(operation: .detail(last.id, Detail(kind: .chamfer, face: 0, edge: 1, edgeReference: rim), 0.5)))
        } else if i % 5 == 4 {
            features.append(Feature(operation: .transform(last.id, Placement(z: i % 10 == 4 ? 1 : -1))))
        } else {
            features.append(Feature(operation: .hole(last.id, .xy, 10 + 10 * Double(holes % 32), 10 + 10 * Double(holes / 32), 5)))
            holes += 1
        }
    }
    return features
}

/// A plate with a hole in every step.
func holes(_ count: Int) -> [Feature] {
    var features = [Feature(operation: .box(330, 170, 10))]
    for i in 0..<count { features.append(Feature(operation: .hole(features.last!.id, .xy, 10 + 10 * Double(i % 32), 10 + 10 * Double(i / 32), 5))) }
    return features
}

/// Separate bodies of 5 steps: a plate, three holes and a shift.
private func branches(_ count: Int) -> [Feature] {
    stride(from: 0, to: count, by: 5).flatMap { first in
        var piece = chain(min(5, count - first))
        piece[0].operation = .box(330, 20, 10)
        return piece
    }
}

private extension Operation {
    /// The same step with another size. Nil when this benchmark does not know how.
    func resized(by delta: Double) -> Operation? {
        switch self {
        case .box(let x, let y, let z): return .box(x + delta, y, z)
        case .extrude(let id, let height): return .extrude(id, height + delta)
        case .hole(let id, let plane, let u, let v, let d): return .hole(id, plane, u, v, d + delta)
        case .detail(let id, let detail, let size): return .detail(id, detail, size + delta)
        case .transform(let id, var motion): motion.x += delta; return .transform(id, motion)
        case .gear(var gear): gear.thickness += delta; return .gear(gear)
        default: return nil
        }
    }
}

/// The same figure as «Memoria» in Activity Monitor, at its highest.
private func peakFootprint() -> Int {
    var usage = rusage_info_v4()
    let status = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    precondition(status == 0)
    return Int(usage.ri_lifetime_max_phys_footprint)
}

private func load() -> String {
    var values = [0.0, 0, 0]
    getloadavg(&values, 3)
    return values.map { String(format: "%.2f", $0) }.joined(separator: " ")
}

private func milliseconds<T>(_ action: () throws -> T) rethrows -> (time: Double, value: T) {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = try Kernel.queue.sync(execute: action)
    return (Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6, value)
}

private func median(_ values: [Double]) -> Double {
    let sorted = values.sorted(), middle = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}

private func show(_ label: String, _ values: [Double]) {
    let middle = median(values), spread = median(values.map { abs($0 - middle) })
    print("\(label.padding(toLength: 34, withPad: " ", startingAt: 0))" + String(format: "%10.2f ms  ± %.2f  [%.2f, %.2f]  n %d",
                                                                                 middle, spread, values.min()!, values.max()!, values.count))
}

/// Where the time of `action` goes, as seen by `sample` once per millisecond. The first name found from the outside in decides.
private func shares(seconds: Int, of action: () throws -> Void) throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("otriform-\(getpid()).sample")
    defer { try? FileManager.default.removeItem(at: file) }
    let sampler = Process()
    sampler.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
    sampler.arguments = ["\(getpid())", "\(seconds)", "1", "-mayDie", "-file", file.path]
    sampler.standardOutput = FileHandle.nullDevice
    sampler.standardError = FileHandle.nullDevice
    try sampler.run()
    while sampler.isRunning { try Kernel.queue.sync(execute: action) }
    precondition(sampler.terminationStatus == 0, "sample failed")
    let text = try String(contentsOf: file, encoding: .utf8)
    if let keep = environment["OTRIFORM_BENCH_SAMPLE"] { try text.write(toFile: keep, atomically: true, encoding: .utf8) }

    func group(_ name: String) -> String? {
        if name.contains("fx_mesh") { return "triangulación" }
        if name.contains("fx_edge_topology") || name.contains("NamedTopology") || name.contains("Selection") { return "topología" }
        if name.contains("fx_origins") || name.contains("faceNames") || name.contains("FaceName") { return "nombres" }
        if name.contains("fx_measure") { return "medidas" }
        return name.hasPrefix("fx_") && !name.contains("fx_free") ? "operaciones" : nil
    }
    var stack: [(depth: Int, group: String?)] = [], own: [String: Int] = [:], total = 0
    for line in text.components(separatedBy: "Call graph:\n").last!.split(separator: "\n") {
        guard let digit = line.firstIndex(where: \.isNumber) else { break }
        let depth = line.distance(from: line.startIndex, to: digit), words = line[digit...].split(separator: " ", maxSplits: 1)
        guard words.count == 2, let count = Int(words[0]) else { break }
        while let last = stack.last, last.depth >= depth { stack.removeLast() }
        // The main thread, which does the work, comes first.
        if stack.isEmpty, total > 0 { break }
        let parent = stack.last?.group, mine = parent ?? group(String(words[1]))
        // The samples of a line include those of the lines inside it.
        if stack.isEmpty { total = count } else { own[parent ?? "resto", default: 0] -= count }
        own[mine ?? "resto", default: 0] += count
        stack.append((depth, mine))
    }
    precondition(total > 100, "sample did not see the main thread")
    print("Reparto al abrir (\(total) muestras): " + own.sorted { $0.value > $1.value }.map {
        "\($0.key) " + String(format: "%.1f %%", 100 * Double($0.value) / Double(total))
    }.joined(separator: ", "))
}

/// Regenerates the documents one after the other and compares the size of what is kept in the end with what letting go of it frees.
private func showKept(_ label: String, _ projects: [Project]) throws {
    Kernel.forget()
    for project in projects { _ = try Kernel.queue.sync { try Kernel.regenerate(project) } }
    let thought = Kernel.queue.sync { Kernel.keptBytes }, before = bytesInUse()
    Kernel.forget()
    Kernel.queue.sync {}
    let real = before - bytesInUse(), mib = 1024.0 * 1024
    print("\(label): lo guardado se estima en " + String(format: "%.1f MiB y ocupa %.1f MiB (%.2f)", Double(thought) / mib, Double(real) / mib, Double(thought) / Double(real)))
}

/// False when nobody asked for it.
func runRegenerationBenchmark() throws -> Bool {
    guard let request = environment["OTRIFORM_BENCH"] else { return false }
    if request == "boceto" { try runSketchBenchmark(); return true }
    let words = request.split(separator: " ", maxSplits: 1).map(String.init)
    var project: Project
    switch (words.first, words.count == 2 ? Int(words[1]) : nil) {
    case ("cadena", let count?): project = Project(features: chain(count))
    case ("taladros", let count?): project = Project(features: holes(count))
    case ("ramas", let count?): project = Project(features: branches(count))
    case ("archivo", _) where words.count == 2: project = try JSONDecoder().decode(Project.self, from: Kernel.read(URL(fileURLWithPath: words[1])))
    default: throw CADFailure.message("OTRIFORM_BENCH: «cadena N», «ramas N» o «archivo RUTA».")
    }
    setvbuf(stdout, nil, _IOLBF, 0)
    print("\(request) · carga \(load())")
    // The first one also loads Open CASCADE, so it does not count.
    let opened = try Kernel.queue.sync { try Kernel.regenerate(project) }
    precondition(opened.stops.isEmpty, "The benchmark has stopped steps")
    project = opened.project
    if environment["OTRIFORM_BENCH_KEPT"] == "1" {
        Kernel.queue.sync { Kernel.keptLimit = .max }
        try showKept("De una vez", [project])
        try showKept("Paso a paso", (1...project.features.count).map { Project(features: Array(project.features.prefix($0))) })
        return true
    }
    let count = project.features.count, data = try JSONEncoder().encode(project)
    func editable(_ start: Int, _ step: Int) -> Int {
        stride(from: start, through: step > 0 ? count - 1 : 0, by: step).first { project.features[$0].operation.resized(by: 0.1) != nil }!
    }
    let edits = [("editar el primero", editable(0, 1)), ("editar el intermedio", editable(count / 2, 1)), ("editar el último", editable(count - 1, -1))]
    func edited(_ i: Int, _ round: Int) -> (Project, UUID) {
        // A size of its own in every round, or a cache would find the result of the one before.
        var next = project
        next.features[i].operation = next.features[i].operation.resized(by: 0.001 * Double(round + 1))!
        return (next, next.features[i].id)
    }
    print("\(count) pasos, \(opened.bodies.count) cuerpos, se editan los pasos \(edits.map { "\($0.1 + 1)" }.joined(separator: ", "))")

    var times: [String: [Double]] = [:]
    let rounds = Int(environment["OTRIFORM_BENCH_ROUNDS"] ?? "") ?? 7
    for round in 0..<rounds {
        // Nothing is left of the document when it is opened, and every edit starts from it as it was, like the one before undone.
        Kernel.forget()
        times["abrir", default: []].append(try milliseconds { try Kernel.regenerate(JSONDecoder().decode(Project.self, from: data)) }.time)
        for (label, i) in edits {
            let (next, id) = edited(i, round)
            let result = try milliseconds { try Kernel.regenerate(next, from: project, needed: [id]) }
            precondition(result.value.stops.isEmpty)
            times[label, default: []].append(result.time)
            times["deshacer · " + label, default: []].append(try milliseconds { try Kernel.regenerate(project) }.time)
            if i == edits.last!.1 {
                times["rehacer · " + label, default: []].append(try milliseconds { try Kernel.regenerate(result.value.project) }.time)
                _ = try milliseconds { try Kernel.regenerate(project) }
            }
        }
        // From nothing as well, to know what each part costs.
        Kernel.forget()
        // Without the bodies: no meshes, and only the measures that the steps need.
        times["solo evaluar", default: []].append(try milliseconds { try Kernel.centers(project) }.time)
        Kernel.forget()
        let half = Project(features: Array(project.features.prefix(edits[1].1)))
        times["evaluar antes del intermedio", default: []].append(try milliseconds { try Kernel.centers(half) }.time)
        Kernel.forget()
        let before = Project(features: Array(project.features.prefix(edits[2].1)))
        times["evaluar antes del último", default: []].append(try milliseconds { try Kernel.centers(before) }.time)
    }
    let labels = edits.map(\.0)
    for label in ["abrir"] + labels + labels.map({ "deshacer · " + $0 }) + ["rehacer · " + labels.last!, "solo evaluar", "evaluar antes del intermedio", "evaluar antes del último"] {
        show(label, times[label]!)
    }
    let peak = peakFootprint()
    _ = try Kernel.queue.sync { try Kernel.regenerate(project) }
    let kept = Kernel.queue.sync { Kernel.keptBytes }
    Kernel.forget()
    Kernel.queue.sync {}

    let empty = bytesInUse()
    // The closure keeps the shapes of every step, with their names and the topology of those that needed it.
    var center: ((UUID) throws -> SIMD3<Double>)? = try Kernel.queue.sync { try Kernel.centers(project) }
    let all = bytesInUse() - empty
    _ = try center!(opened.bodies.last!.id)
    center = nil
    let left = bytesInUse() - empty
    let meshes = opened.bodies.reduce(0) { $0 + ($1.vertices.count + $1.outlines.count) * MemoryLayout<FXVertex>.stride }
    // A shape that has been meshed keeps the triangles of Open CASCADE too. A bearing, with its loose solids, cannot be read back.
    let brep = try Kernel.importSTEP(Kernel.export(project, body: opened.bodies.last { $0.raceEnds == nil }!.id, stl: false, deflection: 0.05))
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("otriform-\(getpid()).brep")
    try brep.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    var error = FXError(), mesh = FXMesh()
    let shape = fx_import(file.path, 1, &error)!, bare = bytesInUse()
    precondition(fx_mesh(shape, 0.05, &mesh, &error) != 0)
    fx_free_mesh(mesh)
    let triangles = bytesInUse() - bare
    fx_free_shape(shape)
    func kib(_ bytes: Int) -> String { String(format: "%.1f KiB", Double(bytes) / 1024) }
    print("Memoria: máximo del proceso \(kib(peak)), formas y nombres de todos los pasos \(kib(all)) (\(kib(all / count)) por paso; lo guardado se estima en \(kib(kept)), quedan \(kib(left)) al soltarlas)")
    print("Mallas de los \(opened.bodies.count) cuerpos \(kib(meshes)), triángulos de OCCT en el último cuerpo \(kib(triangles)), documento \(kib(data.count))")

    if environment["OTRIFORM_BENCH_SHARES"] != "0" {
        // Two regenerations or more: the samples begin and end anywhere in one.
        try shares(seconds: max(8, Int(median(times["abrir"]!) / 500) + 1)) { Kernel.forget(); _ = try Kernel.regenerate(project) }
    }
    print("Carga al terminar \(load())")
    return true
}
