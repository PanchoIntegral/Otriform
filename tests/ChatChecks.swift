import AppKit
import PDFKit

@MainActor
private final class ScriptedProvider: ChatProvider {
    var connection = ChatConnection.connected("Prueba")
    var onConnectionChange: (() -> Void)?
    var requests: [ChatRequest] = []
    var answer = ChatResponse(message: "", operations: [])
    /// Answers that go before `answer`, one for each request.
    var queue: [ChatResponse] = []
    var failure: Error?
    var runaways = 0
    /// While true, answers wait and ignore cancellation, like a server that replies late.
    var held = false
    var finished = 0

    func check() async { connection = .connected("Prueba"); onConnectionChange?() }
    func disconnect() async {}
    var models = [ChatModel(id: "", name: "Automático"), ChatModel(id: "x", name: "X", efforts: ["low", "high"])]
    func respond(to request: ChatRequest, onText: @escaping @MainActor (String, Int) -> Void) async throws -> ChatResponse {
        requests.append(request)
        let answer = queue.isEmpty ? answer : queue.removeFirst(), failure = failure
        onText("…", 0)
        if runaways > 0 { runaways -= 1; throw ChatFailure.runaway("prueba") }
        while held { await withCheckedContinuation { done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { done.resume() } } }
        defer { finished += 1 }
        if let failure { throw failure }
        onText(answer.message, answer.operations.count)
        return answer
    }
}

@MainActor
private func wait(_ reason: String, until condition: () -> Bool) async throws {
    for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    precondition(condition(), reason)
}

private func operations(_ json: String) throws -> [AgentOperation] {
    try JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8))
}

private func checkChatParsing() throws {
    let full = #"{"message" : "Placa \"A\"\nØ6 \u00f1 \ud83d\ude00 \\ fin","operations":[]}"#
    let expected = "Placa \"A\"\nØ6 ñ 😀 \\ fin"
    let decoded = try ChatResponse.decode(full)
    precondition(decoded.message == expected)
    precondition(ChatResponse.partialMessage(in: full) == expected)
    for count in 0...full.count {
        let partial = ChatResponse.partialMessage(in: String(full.prefix(count)))
        precondition(expected.hasPrefix(partial), "\(count): \(partial)")
    }
    precondition(ChatResponse.partialMessage(in: #"{"message":"a\u00"#) == "a")
    precondition(ChatResponse.partialMessage(in: #"{"message":"a\ud83d\ude"#) == "a")
    let box = #"{"type":"create_box","widthMm":1,"lengthMm":1,"heightMm":1}"#
    for bad in ["", "{", #"{"message":"a"}"#, #"{"message":" ","operations":[]}"#,
                #"{"message":"a","operations":["# + Array(repeating: box, count: OperationCatalog.maxOperations + 1).joined(separator: ",") + "]}"] {
        do {
            _ = try ChatResponse.decode(bad)
            fatalError("Invalid answer accepted: \(bad)")
        } catch { precondition(error as? ChatFailure == .invalidResponse) }
    }
}

/// Long valid answers pass whole. Those that repeat, never end or grow too much are cut.
private func checkChatStream() throws {
    func read(_ json: String) throws -> [(message: String, operations: Int)] {
        var stream = ChatStream(), shown: [(message: String, operations: Int)] = []
        var rest = Substring(json)
        while !rest.isEmpty { if let new = try stream.append(String(rest.prefix(3))) { shown.append(new) }; rest = rest.dropFirst(3) }
        precondition(stream.json == json)
        return shown
    }
    let head = #"{"message":"Con \"type\" y \"operations\" ñ","operations":["#
    let points = (0..<128).map { "[\(Double($0) * 1.234),\(Double($0 * $0) * 0.01)]" }.joined(separator: ",")
    let straight = Array(repeating: "0.0", count: 128).joined(separator: ",")
    let polygon = #"{"arcsDegrees":[\#(straight)],"pointsMm":[\#(points)],"type":"create_polygon"}"#
    let shown = try read(head + Array(repeating: polygon, count: 5).joined(separator: ",") + "]}")
    precondition(shown.last! == (#"Con "type" y "operations" ñ"#, 5) && shown.map(\.operations).max() == 5)
    let box = { (n: Int) in #"{"type":"create_box","resultRef":"b\#(n)","widthMm":\#(n).5},"# }
    let full = try read(head + (0..<60).map(box).joined())
    precondition(full.last!.operations == 60)
    let noise = (0..<9000).map { "[\($0 * 7919 % 9973).\($0)]" }.joined(separator: ",")
    for (tail, how) in [(String(repeating: " ", count: 600), "espacios sin fin"), (String(repeating: "3", count: 600), "un número sin fin"),
                        (String(repeating: "[1.5,2.5],", count: 300), "texto repetido"), (noise, "demasiado larga"),
                        ((0..<80).map(box).joined(), "demasiadas operaciones")] {
        do { _ = try read(head + tail); fatalError("Not cut: \(how)") }
        catch { precondition(error as? ChatFailure == .runaway(how), "\(error)") }
    }
}

/// Every schema variant, filled only with its own fields, must be an operation the project accepts.
private func checkChatSchema() throws {
    let data = try JSONSerialization.data(withJSONObject: ChatDesign.schema, options: .sortedKeys)
    let text = String(decoding: data, as: UTF8.self)
    precondition(text.range(of: #""message":{"#)!.lowerBound < text.range(of: #""operations":{"#)!.lowerBound)
    let allowed: Set = ["type", "properties", "required", "additionalProperties", "items", "anyOf", "enum"]
    func audit(_ node: [String: Any]) {
        precondition(allowed.isSuperset(of: node.keys), "\(node.keys)")
        if let fields = node["properties"] as? [String: [String: Any]] {
            precondition(node["additionalProperties"] as? Bool == false)
            precondition(Set(node["required"] as! [String]) == Set(fields.keys))
            fields.values.forEach(audit)
        }
        if let items = node["items"] as? [String: Any] { audit(items) }
        (node["anyOf"] as? [[String: Any]])?.forEach(audit)
    }
    audit(ChatDesign.schema)

    let body = Feature(operation: .box(60, 40, 10)), other = Feature(operation: .cylinder(5, 20))
    let sketch = Feature(operation: .sketch(.xy, false, 0, 0, 10, 10))
    let project = Project(features: [body, other, sketch])
    let path = Feature(operation: .polygon(PolygonSketch(openPath: true, vertices: [[0, 0], [10, 0]].map { SketchVertex(position: $0) })))
    let copy = Feature(operation: .transform(body.id, Placement(x: 100, copy: true))), hole = Feature(operation: .hole(body.id, .xy, 5, 5, 2))
    let list = (ChatDesign.schema["properties"] as! [String: [String: Any]])["operations"]!["items"] as! [String: Any]
    var covered: Set<String> = []
    for variant in list["anyOf"] as! [[String: Any]] {
        let fields = variant["properties"] as! [String: [String: Any]]
        for type in fields["type"]!["enum"] as! [String] {
            var value: [String: Any] = [:]
            for (name, field) in fields {
                switch name {
                case "type": value[name] = type
                case "target": value[name] = (type == "update_copies" ? hole : type == "extrude" || type == "delete_body" ? sketch : body).id.uuidString
                case "tool": value[name] = (type == "rib" || type == "curve_feature_pattern" ? path : other).id.uuidString
                case "featureId": value[name] = (type == "remove_feature" ? sketch : body).id.uuidString
                case "parameter": value[name] = "height"
                case "variables": value[name] = "ancho=60"
                case "expression": value[name] = "10 mm"
                case "replacement": value[name] = "Base"
                case "resultRef": value[name] = "r"
                case "pointsMm": value[name] = [[0, 0], [10, 0], [0, 10]]
                case "arcsDegrees", "holesMm": value[name] = [Double]()
                case "pivotMm": value[name] = [0, 0, 0]
                case "legsMm": value[name] = [10, 10]
                case "anglesDegrees": value[name] = [90]
                case "count": value[name] = 2
                case "metric": value[name] = 6
                case "startMm": value[name] = [0, 0, 0]
                // A box: face 5 is its base and face 1 one of its walls.
                case "neutralFaceNumber": value[name] = 5
                case "faceNumbers": value[name] = [1]
                case "tubeRadiusMm": value[name] = 0.5
                default:
                    if let options = field["enum"] as? [String] { value[name] = options[0] }
                    else { value[name] = ["boolean": true, "string": "x"][field["type"] as! String] ?? 1 as Any }
                }
            }
            var start = type == "update_copies" ? Project(features: [body, copy, hole]) : project
            // A rib follows an open path.
            if type == "rib" || type == "curve_feature_pattern" { start.features.append(path) }
            // A free sweep takes a section across the start of the path; a transition, sketches in order.
            if type == "profile_sweep" {
                let section = Feature(operation: .sketch(.yz, false, 0, 0, 2, 2))
                start = Project(features: [section, path])
                (value["target"], value["tool"], value["offsetMm"]) = (section.id.uuidString, path.id.uuidString, 0)
            }
            if type == "guided_loft" {
                (value["sectionIds"], value["offsetsMm"], value["guideIds"]) = ([sketch.id.uuidString, sketch.id.uuidString], [0, 10], [String]())
            }
            // Patterns repeat a step, not a body.
            if ["linear_feature_pattern", "circular_feature_pattern", "curve_feature_pattern", "mirror_feature"].contains(type) {
                start = Project(features: type == "curve_feature_pattern" ? [body, hole, path] : [body, hole])
                value["target"] = hole.id.uuidString
                if type == "mirror_feature" { value["offsetMm"] = 20 }
            }
            let operation = try JSONDecoder().decode(AgentOperation.self, from: JSONSerialization.data(withJSONObject: value))
            if type == "rename_configuration" { start = try start.configured(.create("Base")) }
            if type == "activate_configuration" || type == "delete_configuration" {
                start = try start.configured(.create("x")).configured(.create("Base"))
                if type == "delete_configuration" { start = try start.configured(.activate("x")) }
            }
            let result = try start.applying([operation])
            let added = type.hasPrefix("set_") || type.hasSuffix("_configuration") || type == "update_copies" || type == "rename" ? 0 : ["remove_feature", "delete_body"].contains(type) ? -1
                : ["create_sphere", "create_cone", "create_torus", "emboss", "engrave"].contains(type) ? 2 : 1
            precondition(result.features.count == start.features.count + added, type)
            precondition(OperationCatalog.guide.contains(type) || type.hasPrefix("create_") || type == "intersect", "\(type) has no guide")
            covered.insert(type)
        }
    }
    precondition(covered.count == 62, "\(covered.count) \(covered)")
}

/// Names, batches and what the history lists of them.
private func checkChatHistory() throws {
    let steps = try operations(#"""
        [{"type":"create_box","resultRef":"a","name":" Base\n del  ala ","widthMm":5,"lengthMm":5,"heightMm":5},
         {"type":"create_cylinder","resultRef":"b","name":"Hueco","radiusMm":1,"heightMm":9},
         {"type":"subtract","resultRef":"c","name":"Ala","target":"a","tool":"b"},
         {"type":"pattern_copies","target":"c","name":"Ala","count":3,"dxMm":10,"dyMm":0,"dzMm":0,"axis":"Z","degrees":0,"pivotMm":[0,0,0]},
         {"type":"create_sphere","resultRef":"s","name":"","radiusMm":2}]
        """#)
    let manual = Feature(operation: .box(1, 1, 1))
    let project = try Project(features: [manual]).applying(steps, title: "Alas")
    let features = project.features
    precondition(features.map(\.title) == ["Caja", "Base del ala", "Hueco", "Ala", "Ala 2", "Ala 3", "Perfil libre", "Revolución"], "\(features.map(\.title))")
    precondition(features[3].kind == "Resta" && features[3].agentView.title == "Resta" && features[3].agentView.name == "Ala")
    precondition(features[0].batch == nil && Set(features.dropFirst().map(\.batch)).count == 1 && features[1].batch?.title == "Alas")

    let bodies = Set([0, 3, 4, 5, 7].map { features[$0].id }), batch = features[1].batch!.id
    let closed = HistoryRow.rows(features, bodies: bodies, expanded: [])
    precondition(closed.map(\.id) == [features[0].id, batch] + [3, 4, 5, 7].map { features[$0].id })
    guard case .batch(_, 7) = closed[1] else { fatalError("Wrong step count") }
    precondition(HistoryRow.rows(features, bodies: bodies, expanded: [batch]).count == features.count + 1)

    // Editing keeps the batch and the name unless a new one comes, and a lone step needs no header.
    let edits = try operations(#"""
        [{"type":"create_box","resultRef":"\#(features[1].id)","widthMm":6,"lengthMm":5,"heightMm":5},
         {"type":"rename","featureId":"\#(manual.id)","name":"Fuselaje"},
         {"type":"create_cylinder","resultRef":"z","name":"Motor","radiusMm":1,"heightMm":9}]
        """#)
    let edited = try project.applying(edits, title: "Otra")
    precondition(edited.features[0].name == "Fuselaje" && edited.features[1].name == "Base del ala" && edited.features[1].batch?.id == batch)
    precondition(HistoryRow.rows(edited.features, bodies: [], expanded: []).count == 3)
    let reopened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(edited))
    precondition(reopened.features.map(\.title) == edited.features.map(\.title) && reopened.features[1].batch == edited.features[1].batch)
    do { _ = try project.applying(operations(#"[{"type":"rename","featureId":"\#(manual.id)","name":" "}]"#)); fatalError("Empty name accepted") } catch {}
}

private func checkComponents() {
    let motor = Feature(operation: .cylinder(5, 20), component: "Dron/Motores")
    let second = Feature(operation: .transform(motor.id, Placement(x: 50, copy: true)))
    let third = Feature(operation: .mirror(second.id, .xz, 0), component: "Repuestos")
    let drilled = Feature(operation: .hole(second.id, .xy, 50, 0, 2)), loose = Feature(operation: .box(1, 1, 1))
    let project = Project(features: [motor, second, third, drilled, loose])
    precondition(project.components == [motor.id: "Dron/Motores", second.id: "Dron/Motores", third.id: "Repuestos", drilled.id: "Dron/Motores"])
    precondition(project.originals == [motor.id: motor.id, second.id: motor.id, third.id: motor.id, drilled.id: drilled.id, loose.id: loose.id])
}

/// Saved conversations survive the app, and the model learns that the part may be another one.
@MainActor
private func checkSavedChats(_ provider: ScriptedProvider, _ defaults: UserDefaults, _ archive: ChatArchive) async throws {
    let store = Workspace(), chat = ChatSession(store: store, override: provider, defaults: defaults, archive: archive)
    chat.loadChats()
    precondition(!chat.chats.isEmpty, "The earlier conversations were not saved")
    chat.chats.forEach { chat.delete($0.id) }
    precondition(chat.chats.isEmpty && archive.entries().isEmpty && chat.archiveIssue == nil)

    chat.use(provider.models[1], of: .claude)
    chat.effort = "high"
    provider.answer = ChatResponse(message: "Lista.", operations: try operations(#"[{"type":"create_box","widthMm":1,"lengthMm":2,"heightMm":3}]"#))
    chat.input = "Caja pequeña\ncon detalles"
    chat.send()
    try await wait("No answer.") { !chat.generating }
    precondition(provider.requests.last?.model == "x" && provider.requests.last?.effort == "high")
    precondition(chat.messages[1].proposal?.status == .pending && chat.messages[1].author == "Claude · X")
    let files = FileManager.default, saved = archive.folder.appending(path: chat.chatID.uuidString + ".json")
    let mode = try files.attributesOfItem(atPath: saved.path)[.posixPermissions] as? Int
    precondition(mode == 0o600)

    // The app closes with a proposal on screen.
    let reopened = ChatSession(store: Workspace(), override: provider, defaults: defaults, archive: archive)
    reopened.loadChats()
    precondition(reopened.model.id == "x" && reopened.effort == "high")
    precondition(reopened.chats.map(\.title) == ["Caja pequeña"])
    reopened.input = "Otra vez"
    reopened.open(reopened.chats[0].id)
    precondition(reopened.input == "Otra vez" && reopened.messages.map(\.text) == ["Caja pequeña\ncon detalles", "Lista."])
    precondition(reopened.messages[1].proposal?.status == .expired)
    provider.answer = ChatResponse(message: "Vale.", operations: [])
    for _ in 0..<2 {
        reopened.input = "Sigue"
        reopened.send()
        try await wait("No answer.") { !reopened.generating }
    }
    let last = provider.requests.last!
    precondition(!last.prompt.contains("conversación guardada") && last.history[2].text.contains("conversación guardada"))
    precondition(last.history[1].text.contains("create_box"), "The operations were lost")
    precondition(reopened.chats.count == 1 && archive.entries().count == 1)

    // An unsupported effort is not sent, and the choice comes back with a model that has it.
    provider.models[1].efforts = ["low"]
    precondition(reopened.effort == "low")
    provider.models.removeLast()
    precondition(reopened.model.id.isEmpty && reopened.effort == "high")
    reopened.delete(reopened.chatID)
    precondition(reopened.messages.isEmpty && archive.entries().isEmpty)
    try Data("roto".utf8).write(to: archive.folder.appending(path: UUID().uuidString + ".json"))
    reopened.loadChats()
    precondition(reopened.chats.isEmpty)
}

/// Files become images or text, go with every later request and come back with the saved conversation.
@MainActor
private func checkAttachments(_ provider: ScriptedProvider, _ defaults: UserDefaults, _ archive: ChatArchive) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "otriform-files-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func file(_ name: String, _ data: Data) throws -> URL { let url = folder.appending(path: name); try data.write(to: url); return url }
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3000, pixelsHigh: 1500, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let png = bitmap.representation(using: .png, properties: [:])!
    let picture = try file("foto.png", png), table = try file("medidas.csv", Data("ancho;80\nalto;50 ñ".utf8))
    let document = PDFDocument()
    for index in 0..<12 { document.insert(PDFPage(image: NSImage(data: png)!)!, at: index) }
    document.page(at: 0)!.rotation = 90
    let pdf = try file("plano.pdf", document.dataRepresentation()!)

    // Clear pixels turn white, not black.
    let small = NSBitmapImageRep(data: try ChatAttachment.read(picture, room: 10).files[0].data)!
    precondition(small.pixelsWide == 2000 && small.pixelsHigh == 1000 && small.colorAt(x: 9, y: 9)!.usingColorSpace(.sRGB)!.redComponent > 0.98)
    let pages = try ChatAttachment.read(pdf, room: 3)
    precondition(pages.files.map(\.name) == (1...3).map { "plano.pdf, página \($0)" } && pages.notice?.contains("12") == true)
    let turned = NSBitmapImageRep(data: pages.files[0].data)!, straight = NSBitmapImageRep(data: pages.files[1].data)!
    precondition(turned.pixelsHigh == 2000 && turned.pixelsWide < 2000 && straight.pixelsWide == 2000 && straight.pixelsHigh < 2000)
    for bad in [try file("a.bin", Data([1, 0, 2])), try file("vacio.txt", Data()), try file("pieza.step", Data("ISO".utf8)), folder,
                try file("p.otriform", Data("{}".utf8)), try file("largo.txt", Data(String(repeating: "x", count: ChatAttachment.maxText + 1).utf8))] {
        do { _ = try ChatAttachment.read(bad, room: 10); fatalError("Accepted \(bad.lastPathComponent)") } catch {}
    }

    let chat = ChatSession(store: Workspace(), override: provider, defaults: defaults, archive: archive)
    chat.kind = .claude
    chat.attach([picture, folder, table])
    try await wait("The files were not read.") { !chat.attaching }
    precondition(chat.attachments.map(\.kind) == [.image, .text] && chat.attachmentIssue != nil)
    // The local model cannot read them, and another provider needs a consent that names them.
    chat.kind = .apple
    precondition(!chat.canSend)
    chat.kind = .claude
    provider.answer = ChatResponse(message: "Vale.", operations: [])
    let asked = provider.requests.count
    chat.send()
    precondition(chat.askingConsent && provider.requests.count == asked && chat.attachments.count == 2)
    chat.allowSending()
    try await wait("No answer.") { !chat.generating }
    let image = chat.messages[0].attachments![0]
    precondition(chat.attachments.isEmpty && chat.title == "foto.png" && provider.requests.last!.images == [image])
    precondition(provider.requests.last!.prompt.contains("alto;50 ñ") && provider.requests.last!.prompt.contains(image.label))

    let reopened = ChatSession(store: Workspace(), override: provider, defaults: defaults, archive: archive)
    reopened.open(chat.chatID)
    precondition(reopened.messages[0].attachments == chat.messages[0].attachments, "The attachments were lost")
    reopened.input = "Más alto"
    reopened.send()
    try await wait("No answer.") { !reopened.generating }
    precondition(provider.requests.last!.images == [image] && provider.requests.last!.history[0].text.contains("alto;50 ñ"))
    reopened.attach([pdf])
    try await wait("The file was not read.") { !reopened.attaching }
    precondition(reopened.attachments.count == ChatAttachment.limit)
    reopened.detach(reopened.attachments[0].id)
    precondition(reopened.attachments.count == ChatAttachment.limit - 1)
    reopened.delete(reopened.chatID)
    precondition(!FileManager.default.fileExists(atPath: archive.folder.appending(path: chat.chatID.uuidString).path) && reopened.attachments.isEmpty)
}

@MainActor
private func checkParametricChat() async throws {
    let store = Workspace()
    let start = store.chatSnapshot
    let create = try operations(#"""
    [{"type":"set_variables","variables":"ancho=60 mm"},
     {"type":"create_box","name":"Placa","resultRef":"p","widthMm":1,"lengthMm":40,"heightMm":10},
     {"type":"set_formula","target":"p","parameter":"width","expression":"ancho"},
     {"type":"create_configuration","name":"Normal"},
     {"type":"create_configuration","name":"Grande"},
     {"type":"set_variables","variables":"ancho=90 mm"}]
    """#)
    let preview = try await store.proposeChat(create, from: start)
    precondition(store.preview?.first?.dimensions.x == 90 && store.project.variables == nil)
    precondition(preview.changes.contains { $0.contains("Grande") })
    store.resolveChat(preview.plan.id, approve: false)
    precondition(store.chatSnapshot == start && store.project.features.isEmpty)
    let plan = try await store.proposeChat(create, from: start)
    store.resolveChat(plan.plan.id, approve: true)
    let id = store.project.features[0].id
    precondition(store.bodies[0].dimensions.x == 90 && store.chatContext.contains("formulas") && store.chatContext.contains("Grande"))
    let edit = try operations(#"""
    [{"type":"rename_configuration","name":"Larga"},
     {"type":"activate_configuration","name":"Normal"},
     {"type":"set_suppressed","target":"\#(id)","suppressed":true}]
    """#)
    let pending = try await store.proposeChat(edit, from: store.chatSnapshot)
    precondition(store.preview?.isEmpty == true && store.bodies.count == 1 && pending.changes.contains { $0.contains("Suprimir") })
    store.resolveChat(pending.plan.id, approve: true)
    precondition(store.bodies.isEmpty && store.chatContext.contains("suppressedBy"))
    let restore = try operations(#"""
    [{"type":"set_suppressed","target":"\#(id)","suppressed":false},
     {"type":"delete_configuration","name":"Larga","replacement":""}]
    """#)
    let restored = try await store.proposeChat(restore, from: store.chatSnapshot)
    store.resolveChat(restored.plan.id, approve: true)
    precondition(store.bodies[0].dimensions.x == 60 && store.project.configurations?.others.isEmpty == true)
    let current = store.chatSnapshot
    for bad in [#"[{"type":"set_variables","variables":"ancho=1/0"}]"#,
                #"[{"type":"set_parameter","featureId":"\#(id)","parameter":"width","valueMm":5}]"#,
                #"[{"type":"create_configuration","name":"Otra"},{"type":"set_variables","variables":""},{"type":"activate_configuration","name":"Normal"}]"#,
                #"[{"type":"delete_configuration","name":"Normal","replacement":""}]"#] {
        do { _ = try await store.proposeChat(operations(bad), from: current); preconditionFailure("Invalid edit") }
        catch { precondition(store.chatSnapshot == current && !store.hasProposal) }
    }
    let numbered = try operations(#"[{"type":"press_face","target":"\#(id)","faceNumber":6,"distanceMm":2,"resultRef":"a","name":"Cara"}]"#)
    do { _ = try await store.proposeChat(numbered, from: start); preconditionFailure("Stale face accepted") }
    catch { precondition(error.localizedDescription.contains("cambió")) }
    print("Parametric chat: settings, preview, approval, rejection, stale faces and context passed.")
}

@MainActor
func checkChat() async throws {
    try checkChatParsing()
    try checkChatStream()
    try checkChatHistory()
    checkComponents()
    try checkChatSchema()
    try await checkParametricChat()

    let suite = "otriform.chat.checks." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let provider = ScriptedProvider()
    let plate = try JSONDecoder().decode([AgentOperation].self, from: Data(contentsOf: URL(fileURLWithPath: "tests/plate.json")))
    let volume = 40000 - 360 * Double.pi

    var clock = Date()
    let store = Workspace(now: { clock })
    let archive = ChatArchive(folder: FileManager.default.temporaryDirectory.appending(path: suite))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    let chat = ChatSession(store: store, override: provider, defaults: defaults, archive: archive)
    chat.kind = .claude
    func say(_ text: String, _ message: String = "Listo.", _ operations: [AgentOperation] = []) async throws {
        provider.answer = ChatResponse(message: message, operations: operations)
        chat.input = text
        chat.send()
        try await wait("The answer did not finish.") { !chat.generating }
    }
    func idle() async throws { try await wait("The kernel did not finish.") { !store.busy } }

    // Opening the panel must resolve the initial state, or nothing could be sent.
    provider.connection = .checking
    chat.checkConnection(of: chat.kind)
    try await wait("The connection was never checked.") { chat.connection == .connected("Prueba") }

    // Nothing leaves the app before consent, which is asked once for each external provider.
    chat.input = "Crea una placa"
    chat.send()
    precondition(chat.askingConsent && provider.requests.isEmpty && chat.messages.isEmpty && chat.input == "Crea una placa")
    provider.answer = ChatResponse(message: "¿Qué medidas necesitas?", operations: [])
    chat.allowSending()
    try await wait("No answer after consent.") { !chat.generating }
    precondition(chat.messages.count == 2 && chat.messages[1].text == "¿Qué medidas necesitas?")
    precondition(chat.messages[1].proposal == nil && store.revision == 0 && store.preview == nil)
    precondition(ChatSession(store: Workspace(), override: provider, defaults: defaults, archive: archive).kind == .claude)
    chat.kind = .chatGPT
    chat.input = "x"
    chat.send()
    precondition(chat.askingConsent && provider.requests.count == 1)
    chat.askingConsent = false
    chat.kind = .claude
    chat.input = String(repeating: "x", count: 4001)
    chat.send()
    precondition(!chat.generating && provider.requests.count == 1)

    // A plate over several messages. Cancelling changes nothing.
    try await say("80 × 50 × 10 con cuatro agujeros de 6 mm a 10 mm de los bordes", "Placa preparada.", plate)
    precondition(provider.requests[1].history.map(\.role) == [.user, .assistant])
    precondition(provider.requests[1].history[0].text == "Crea una placa")
    precondition(chat.messages[3].proposal?.status == .pending && chat.messages[3].proposal?.changes.count == 5)
    precondition(abs(store.preview![0].volume - volume) < 0.04 && store.project.features.isEmpty && store.revision == 0)
    chat.resolve(approve: false)
    precondition(chat.messages[3].proposal?.status == .discarded && store.preview == nil && store.revision == 0 && !store.canUndo)

    // Sending with a pending proposal discards it, and the model gets the outcome and its own operations.
    try await say("Repite la propuesta", "Aquí está.", plate)
    precondition(provider.requests[2].prompt.contains("no aplicó") && provider.requests[2].history[3].text.contains("through_hole"))
    try await say("Otra vez", "Aquí está.", plate)
    precondition(chat.messages[5].proposal?.status == .discarded && chat.messages[7].proposal?.status == .pending)
    chat.resolve(approve: true)
    precondition(chat.messages[7].proposal?.status == .applied && store.revision == 1 && store.project.features.count == 5)
    precondition(abs(store.bodies[0].volume - volume) < 0.04)
    store.moveHistory(back: true)
    try await idle()
    precondition(store.project.features.isEmpty && store.bodies.isEmpty && !store.canUndo)
    store.moveHistory(back: false)
    try await idle()
    precondition(store.project.features.count == 5 && abs(store.bodies[0].volume - volume) < 0.04)

    // Editing a parameter, with the current state in the context.
    let box = store.project.features[0].id
    let height = try operations(#"[{"type":"set_parameter","featureId":"\#(box)","parameter":"height","valueMm":20}]"#)
    try await say("Hazla de 20 mm", "Altura preparada.", height)
    let request = provider.requests.last!
    precondition(request.prompt.contains("aplicó la propuesta") && request.body == store.bodies[0].id)
    precondition(request.context.contains(box.uuidString) && request.context.contains(store.bodies[0].id.uuidString))
    precondition(ChatDesign.prompt(for: request).contains(request.context) && !request.context.contains("documentId"))
    precondition(chat.messages.last?.proposal?.changes.count == 1)
    chat.resolve(approve: true)
    precondition(abs(store.bodies[0].volume - 2 * volume) < 0.08)

    // Invalid proposals keep the document and explain why.
    let revision = store.revision
    let negative = try operations(#"[{"type":"create_box","widthMm":-1,"lengthMm":1,"heightMm":1}]"#)
    for bad in [negative, Array(repeating: negative[0], count: OperationCatalog.maxOperations + 1)] {
        try await say("Falla", "Preparada.", bad)
        precondition(chat.messages.last?.issue != nil && chat.messages.last?.proposal == nil)
        precondition(store.revision == revision && store.preview == nil && !store.busy)
    }
    // A model gets the reason and two chances to correct itself. The user only sees the result.
    // An answer without end is asked for once more, and only once.
    var asked = provider.requests.count
    provider.runaways = 1
    try await say("Una polea", "Lista.")
    precondition(provider.requests.count == asked + 2 && provider.requests.last!.prompt.contains("no terminaba"))
    precondition(chat.messages.last?.text == "Lista." && chat.messages.last?.state == .complete)
    asked = provider.requests.count
    provider.runaways = 2
    try await say("Una polea")
    precondition(provider.requests.count == asked + 2 && chat.messages.last?.issue == ChatFailure.runaway("prueba").errorDescription)

    let before = provider.requests.count
    provider.queue = [ChatResponse(message: "Mal.", operations: negative)]
    try await say("Corrige", "Corregida.", plate)
    precondition(provider.requests.count == before + 2 && provider.requests.last!.prompt.contains("no es válida"))
    precondition(provider.requests.last!.history.last!.text.contains("Mal."))
    precondition(chat.messages.last?.text == "Corregida." && chat.messages.last?.issue == nil)
    precondition(chat.messages.last?.proposal?.status == .pending)
    chat.resolve(approve: false)
    try await say("Falla siempre", "Mal.", negative)
    precondition(provider.requests.count == before + 5 && chat.messages.last?.issue?.contains("Caja") == true)

    provider.failure = ChatFailure.limitReached
    try await say("Falla")
    precondition(provider.requests.last!.prompt.contains("no se pudo usar"))
    precondition(chat.messages.last?.state == .failed && chat.messages.last?.issue == ChatFailure.limitReached.errorDescription)
    provider.failure = nil

    // A proposal expires after two minutes.
    try await say("Caduca", "Preparada.", height)
    clock.addTimeInterval(120)
    chat.resolve(approve: true)
    precondition(chat.messages.last?.proposal?.status == .expired && store.revision == revision && store.preview == nil)

    // Late answers. Each case changes something while the provider is still working.
    func late(_ text: String, _ operations: [AgentOperation], _ change: () async throws -> Void) async throws {
        provider.held = true
        provider.answer = ChatResponse(message: "Tarde.", operations: operations)
        let finished = provider.finished
        chat.input = text
        chat.send()
        try await wait("The request did not start.") { chat.messages.last?.text == "…" }
        try await change()
        provider.held = false
        try await wait("The late answer never arrived.") { provider.finished == finished + 1 && !chat.generating }
        try await Task.sleep(for: .milliseconds(20))
        try await idle()
    }
    try await late("Cambia la revisión", height) {
        store.apply(Feature(operation: .cylinder(5, 5)))
        try await idle()
    }
    precondition(chat.messages.last?.issue != nil && chat.messages.last?.proposal == nil && store.preview == nil)
    precondition(store.revision == revision + 1 && store.bodies.count == 2)
    try await late("Cambia la selección", height) { store.selected = store.bodies[0].id }
    // Clicking around does not touch the part, so the answer is still good.
    precondition(chat.messages.last?.issue == nil && chat.messages.last?.proposal?.status == .pending && store.preview != nil)
    chat.resolve(approve: false)
    precondition(store.revision == revision + 1)
    try await late("Solo conversa", []) { store.selected = nil }
    precondition(chat.messages.last?.text == "Tarde." && chat.messages.last?.issue == nil)
    try await late("Detén", height) { chat.stop() }
    precondition(chat.messages.last?.state == .stopped && chat.messages.last?.text == "…" && store.preview == nil)

    // A change of the document while a proposal is pending makes it stale.
    try await say("Obsoleta", "Preparada.", height)
    store.apply(Feature(operation: .box(5, 5, 5)))
    try await idle()
    precondition(chat.messages.last?.proposal?.status == .stale && store.preview == nil && store.bodies.count == 3)

    // Only one proposal at a time between MCP and the chat.
    store.startAgent()
    guard let session = store.session else { fatalError(store.issue ?? "No MCP session") }
    func mcp(_ key: String) async -> AgentReply {
        await store.agentCall(AgentRequest(token: session.token, tool: "propose_design", documentId: store.project.documentId,
            bodyId: nil, baseRevision: store.revision, requestId: key, planId: nil, operations: plate, format: nil, buildVolumeMm: nil))
    }
    let external = await mcp("first")
    precondition(external.status == "pending_approval", external.error ?? "")
    try await say("Choca", "Preparada.", height)
    precondition(chat.messages.last?.issue != nil && store.chatPlan == nil && store.pendingAgentPlan == external.planId)
    store.resolveAgent(approve: false)
    try await say("Ahora sí", "Preparada.", height)
    precondition(chat.messages.last?.proposal?.status == .pending)
    let blocked = await mcp("second")
    precondition(blocked.error == "BUSY" && store.pendingAgentPlan == nil)
    store.stopAgent()
    precondition(chat.messages.last?.proposal?.status == .pending && store.preview != nil)
    chat.reset()
    precondition(chat.messages.isEmpty && store.chatPlan == nil && store.preview == nil)

    // Replacing the document ends the conversation, and the late answer touches neither.
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".otriform")
    defer { try? FileManager.default.removeItem(at: file) }
    try JSONEncoder().encode(Project(features: [Feature(operation: .box(1, 2, 3))])).write(to: file)
    try await late("Cambia el documento", plate) {
        store.open(from: file)
        try await idle()
    }
    precondition(chat.messages.isEmpty && store.preview == nil && store.chatPlan == nil && store.location == file)
    precondition(store.project.features.count == 1 && abs(store.bodies[0].volume - 6) < 1e-6)
    try await checkSavedChats(provider, defaults, archive)
    try await checkAttachments(provider, defaults, archive)
    print("Chat models, saved conversations, proposals, late answers, expiry, MCP exclusion and consent passed.")
}
