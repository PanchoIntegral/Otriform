import Foundation

/// Answers for api.anthropic.com without touching the network.
private final class FakeAnthropic: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var chunks: [String] = []
    nonisolated(unsafe) static var failure: URLError.Code?
    nonisolated(unsafe) static var hangs = false
    nonisolated(unsafe) static var stopped = false
    nonisolated(unsafe) static var last: (request: URLRequest, body: [String: Any])?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { Self.stopped = true }

    override func startLoading() {
        var data = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
        }
        Self.last = (request, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil,
                                                              headerFields: ["content-type": "text/event-stream"])!,
                            cacheStoragePolicy: .notAllowed)
        for chunk in Self.chunks { client?.urlProtocol(self, didLoad: Data(chunk.utf8)) }
        if let failure = Self.failure { client?.urlProtocol(self, didFailWithError: URLError(failure)) }
        else if !Self.hangs { client?.urlProtocolDidFinishLoading(self) }
    }

    static func answer(_ status: Int = 200, _ chunks: [String], failure: URLError.Code? = nil, hangs: Bool = false) {
        (Self.status, Self.chunks, Self.failure, Self.hangs, stopped) = (status, chunks, failure, hangs, false)
    }

    static func event(_ fields: [String: Any]) -> String {
        "event: \(fields["type"]!)\ndata: \(String(decoding: try! JSONSerialization.data(withJSONObject: fields), as: UTF8.self))\n\n"
    }

    static func stream(_ pieces: [String], stop: String) -> [String] {
        [event(["type": "message_start", "message": [String: Any]()]), "event: ping\ndata: {\"type\": \"ping\"}\n\n",
         event(["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]])]
            + pieces.map { event(["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": $0]]) }
            + [event(["type": "message_delta", "delta": ["stop_reason": stop]]), event(["type": "message_stop"])]
    }
}

@MainActor
private func fails(_ provider: any ChatProvider, _ prompt: String, _ expected: ChatFailure, line: UInt = #line) async {
    do {
        _ = try await provider.respond(to: ChatRequest(history: [], prompt: prompt, context: "{}", body: nil)) { _, _ in }
        fatalError("Expected \(expected)", line: line)
    } catch { precondition(error as? ChatFailure == expected, "\(error)", line: line) }
}

/// Starts a generation that never ends, cancels it after the first text and checks how it stops.
@MainActor
private func cancels(_ provider: any ChatProvider) async throws {
    var started = false
    let task = Task {
        try await provider.respond(to: ChatRequest(history: [], prompt: "CASE-hang", context: "{}", body: nil)) { _, _ in started = true }
    }
    try await wait { started }
    task.cancel()
    do { _ = try await task.value; fatalError("Cancelled answer accepted") }
    catch { precondition(error is CancellationError, "\(error)") }
}

@MainActor
private func wait(line: UInt = #line, _ condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    precondition(condition(), "Timed out", line: line)
}

private let answerPieces = ["{\"message\":\"Lista ", "la caja\",\"operations\":[{\"type\":\"create_box\",",
                            "\"resultRef\":\"a\",\"widthMm\":1,\"lengthMm\":2,\"heightMm\":3}]}"]

private func pictureRequest() -> ChatRequest {
    let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    let image = ChatAttachment(id: UUID(), name: "plano.png", kind: .image, data: ChatAttachment.image(from: pixel)!)
    return ChatRequest(history: [], prompt: "Hola", context: "{}", body: nil, images: [image])
}

@MainActor
private func checkClaude() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeAnthropic.self]
    let session = URLSession(configuration: configuration), service = "local.otriform.test." + UUID().uuidString
    let claude = ClaudeProvider(session: session, service: service)
    await claude.check()
    precondition(claude.connection == .disconnected)
    await fails(claude, "Hola", .notConnected)
    await claude.connect(key: "bad\nkey")
    guard case .unavailable = claude.connection else { fatalError("Unsafe key accepted") }

    func failure(_ type: String) -> [String] { ["{\"type\":\"error\",\"error\":{\"type\":\"\(type)\",\"message\":\"m\"}}"] }
    FakeAnthropic.answer(401, failure("authentication_error"))
    await claude.connect(key: "sk-test")
    guard case .unavailable(let reason) = claude.connection else { fatalError("Rejected key accepted") }
    precondition(!reason.contains("sk-test"))
    await claude.check()
    precondition(claude.connection == .disconnected, "A rejected key was stored")

    FakeAnthropic.answer(200, ["{\"data\":[]}"])
    await claude.connect(key: " sk-test\n")
    guard case .connected = claude.connection else { fatalError("\(claude.connection)") }
    precondition(FakeAnthropic.last?.request.value(forHTTPHeaderField: "x-api-key") == "sk-test")
    let reopened = ClaudeProvider(session: session, service: service)
    await reopened.check()
    precondition(reopened.connection == claude.connection, "The key was not kept")

    FakeAnthropic.answer(200, FakeAnthropic.stream(answerPieces, stop: "end_turn"))
    var texts: [String] = []
    let history = [ChatTurn(role: .assistant, text: "sobra"), ChatTurn(role: .user, text: "a"), ChatTurn(role: .assistant, text: "b")]
    let response = try await claude.respond(to: ChatRequest(history: history, prompt: "Caja", context: "{}", body: nil)) { text, _ in texts.append(text) }
    precondition(response.message == "Lista la caja" && response.operations.first?.widthMm == 1)
    precondition(texts.first == "Lista " && texts.last == "Lista la caja")
    let body = FakeAnthropic.last!.body, messages = body["messages"] as! [[String: String]]
    precondition(messages.map { $0["role"] } == ["user", "assistant", "user"] && messages[2]["content"]!.contains("Caja"))
    precondition(body["model"] as? String == "claude-opus-5-6" && body["fallbacks"] as? String == "default")

    _ = try await claude.respond(to: ChatRequest(history: [], prompt: "Caja", context: "{}", body: nil, model: "claude-haiku-5-5", effort: "low")) { _, _ in }
    let small = FakeAnthropic.last!.body
    precondition(small["model"] as? String == "claude-haiku-5-5" && small["fallbacks"] == nil
                 && (small["output_config"] as? [String: Any])?["effort"] as? String == "low")

    let picture = pictureRequest()
    _ = try await claude.respond(to: picture) { _, _ in }
    let blocks = (FakeAnthropic.last!.body["messages"] as! [[String: Any]])[0]["content"] as! [[String: Any]]
    precondition(blocks.map { $0["type"] as? String } == ["text", "image", "text"] && blocks[0]["text"] as? String == picture.images[0].label)

    for (stop, expected) in [("refusal", ChatFailure.refused), ("schema_enforcement_failed", .invalidResponse),
                             ("max_tokens", .other("La respuesta superó la longitud máxima. Pide la pieza por partes."))] {
        FakeAnthropic.answer(200, FakeAnthropic.stream(answerPieces, stop: stop))
        await fails(claude, "Hola", expected)
    }
    FakeAnthropic.answer(200, FakeAnthropic.stream([answerPieces[0] + answerPieces[1]] + Array(repeating: " \n", count: 300), stop: "end_turn"))
    await fails(claude, "Hola", .runaway("espacios sin fin"))
    for (status, type, expected) in [(402, "billing_error", ChatFailure.limitReached), (429, "rate_limit_error", .limitReached),
                                     (529, "overloaded_error", .overloaded),
                                     (403, "permission_error", .other("La clave no tiene permiso para usar este modelo."))] {
        FakeAnthropic.answer(status, failure(type))
        await fails(claude, "Hola", expected)
    }
    FakeAnthropic.answer(502, ["<html>"])
    await fails(claude, "Hola", .overloaded)
    FakeAnthropic.answer(200, [FakeAnthropic.event(["type": "error", "error": ["type": "overloaded_error", "message": "m"]])])
    await fails(claude, "Hola", .overloaded)
    // When the enforced schema is refused, the same request goes again with the schema as text.
    func format() -> Any? { (FakeAnthropic.last!.body["output_config"] as? [String: Any])?["format"] }
    precondition(format() != nil)
    let refusal = "{\"type\":\"error\",\"error\":{\"type\":\"invalid_request_error\",\"message\":\"Schema is too complex for compilation\"}}"
    FakeAnthropic.answer(400, [refusal])
    await fails(claude, "Hola", .other("Claude rechazó la solicitud. Schema is too complex for compilation"))
    let system = (FakeAnthropic.last!.body["system"] as! [[String: Any]])[0]["text"] as! String
    precondition(format() == nil && system.contains("pattern_union") && system.contains("additionalProperties"))
    FakeAnthropic.answer(200, FakeAnthropic.stream(["```json\n"] + answerPieces + ["\n```"], stop: "end_turn"))
    let plain = try await claude.respond(to: ChatRequest(history: [], prompt: "Caja", context: "{}", body: nil)) { _, _ in }
    precondition(plain.operations.count == 1 && format() == nil)
    // Cut connections: with an error and with a silent end.
    FakeAnthropic.answer(200, Array(FakeAnthropic.stream(answerPieces, stop: "end_turn").prefix(4)), failure: .networkConnectionLost)
    await fails(claude, "Hola", .offline)
    FakeAnthropic.answer(200, Array(FakeAnthropic.stream(answerPieces, stop: "end_turn").prefix(4)))
    await fails(claude, "Hola", .offline)
    FakeAnthropic.answer(200, Array(FakeAnthropic.stream(answerPieces, stop: "end_turn").prefix(4)), hangs: true)
    try await cancels(claude)
    try await wait { FakeAnthropic.stopped }
    FakeAnthropic.answer(401, failure("authentication_error"))
    await fails(claude, "Hola", .invalidCredentials)
    guard case .unavailable = claude.connection else { fatalError("A rejected key looks connected") }
    await claude.disconnect()
    precondition(claude.connection == .disconnected)
    await reopened.check()
    precondition(reopened.connection == .disconnected, "The key survived disconnecting")
}

@MainActor
private func checkChatGPT() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "otriform-codex-" + UUID().uuidString)
    let suite = "otriform-test-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
    defer {
        try? FileManager.default.removeItem(at: home)
        defaults.removePersistentDomain(forName: suite)
    }
    func logged(_ text: String) -> Bool {
        (try? String(contentsOf: home.appending(path: "log"), encoding: .utf8))?.contains(text) == true
    }
    let fake = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "tests/fake_codex.py")
    let gpt = ChatGPTProvider(home: home, executable: fake, defaults: defaults)
    var opened: [URL] = []
    gpt.openBrowser = { opened.append($0) }
    await gpt.check()
    precondition(gpt.connection == .disconnected, "\(gpt.connection)")
    await fails(gpt, "Hola", .notConnected)

    let abandoned = Task { await gpt.connect() }
    try await wait { !opened.isEmpty }
    gpt.cancelConnect()
    await abandoned.value
    precondition(gpt.connection == .disconnected && opened.first?.scheme == "https")

    // Changing to a code replaces the sign-in that the browser never finished.
    let stuck = Task { await gpt.connect() }
    try await wait { gpt.page != nil }
    precondition(gpt.page?.code == nil)
    gpt.openPage()
    precondition(opened.count == 3 && opened[1] == opened[2])
    let coded = Task { await gpt.connect(withCode: true) }
    try await wait { gpt.page?.code != nil }
    await stuck.value
    precondition(gpt.connection == .connecting && gpt.page?.code == "ABCD-12345", "The old sign-in ended the new one")
    precondition(opened.last?.path == "/device")
    try await wait { logged("cancelled login-2") }
    gpt.cancelConnect()
    await coded.value
    precondition(gpt.connection == .disconnected && gpt.page == nil)

    try Data().write(to: home.appending(path: "allow"))
    await gpt.connect(withCode: true)
    precondition(gpt.connection == .connected("a@example.com · Plus"), "\(gpt.connection)")

    var texts: [String] = []
    let history = [ChatTurn(role: .user, text: "placa anterior"), ChatTurn(role: .assistant, text: "{}")]
    let response = try await gpt.respond(to: ChatRequest(history: history, prompt: "CASE-memory", context: "{}", body: nil)) { text, _ in texts.append(text) }
    precondition(response.message == "Lista la caja ñ" && response.operations.first?.heightMm == 3)
    precondition(texts.count >= 2 && texts.last == response.message && !texts.contains("Un aviso"), "\(texts)")

    precondition(logged("turn None medium"))
    precondition(gpt.models.map(\.name) == ["Automático", "GPT A"] && gpt.models[1].efforts == ["low", "high"], "\(gpt.models)")
    _ = try await gpt.respond(to: ChatRequest(history: [], prompt: "Hola", context: "{}", body: nil, model: "gpt-a", effort: "high")) { _, _ in }
    precondition(logged("turn gpt-a high"))
    let picture = pictureRequest()
    _ = try await gpt.respond(to: picture) { _, _ in }
    precondition(logged("image after " + picture.images[0].label))

    await fails(gpt, "CASE-limit", .limitReached)
    await fails(gpt, "CASE-offline", .offline)
    await fails(gpt, "CASE-busy", .overloaded)
    _ = try await gpt.respond(to: ChatRequest(history: [], prompt: "CASE-ask", context: "{}", body: nil)) { _, _ in }
    precondition(logged("refused"))
    try await cancels(gpt)
    try await wait { logged("interrupted") }
    let stops = (try String(contentsOf: home.appending(path: "log"), encoding: .utf8)).components(separatedBy: "interrupted").count
    await fails(gpt, "CASE-runaway", .runaway("un número sin fin"))
    try await wait { // The turn would go on spending the plan.
        (try? String(contentsOf: home.appending(path: "log"), encoding: .utf8))?.components(separatedBy: "interrupted").count == stops + 1
    }
    await fails(gpt, "CASE-die", .other("Codex se cerró inesperadamente. Inténtalo de nuevo."))
    // The next message starts a new process.
    _ = try await gpt.respond(to: ChatRequest(history: [], prompt: "Hola", context: "{}", body: nil)) { _, _ in }
    await fails(gpt, "CASE-auth", .invalidCredentials)
    precondition(gpt.connection == .disconnected)

    await gpt.use(executable: URL(fileURLWithPath: "/bin/echo"))
    precondition(gpt.connection == .unavailable("El archivo elegido no es Codex.") && gpt.executable == fake)
    await gpt.use(executable: fake)
    precondition(ChatGPTProvider(home: home, defaults: defaults).executable?.path == fake.path)
    guard case .connected = gpt.connection else { fatalError("\(gpt.connection)") }
    await gpt.disconnect()
    precondition(gpt.connection == .disconnected)
    precondition(!FileManager.default.fileExists(atPath: home.appending(path: "account").path))
    await gpt.check()
    precondition(gpt.connection == .disconnected)
    await gpt.disconnect()
}

@MainActor
private func checkClaudeCode() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "otriform-claude-" + UUID().uuidString)
    let suite = "otriform-test-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
    let fake = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "tests/fake_claude.py")
    let old = home.appending(path: "old-claude")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: home)
        defaults.removePersistentDomain(forName: suite)
    }
    try FileManager.default.copyItem(at: fake, to: old)
    func count(_ text: String) -> Int {
        ((try? String(contentsOf: home.appending(path: "log"), encoding: .utf8)) ?? "").components(separatedBy: text).count - 1
    }

    let outdated = ClaudeCodeProvider(home: home, candidates: [old, home.appending(path: "none")], defaults: defaults)
    await outdated.check()
    guard case .unavailable = outdated.connection, outdated.executable == nil else { fatalError("\(outdated.connection)") }
    let claude = ClaudeCodeProvider(home: home, candidates: [old, fake], defaults: defaults)
    await claude.check()
    precondition(claude.connection == .disconnected && claude.executable == fake, "\(claude.connection)")
    await fails(claude, "Hola", .notConnected)

    // Starting over ends the first sign-in, and cancelling ends the second.
    let first = Task { await claude.connect() }
    try await wait { count("login") == 1 }
    let second = Task { await claude.connect() }
    try await wait { count("login") == 2 }
    await first.value
    precondition(claude.connection == .connecting && count("terminated") == 1)
    claude.cancelConnect()
    await second.value
    precondition(claude.connection == .disconnected && count("terminated") == 2)
    try Data().write(to: home.appending(path: "allow"))
    await claude.connect()
    precondition(claude.connection == .connected("a@example.com · Max"), "\(claude.connection)")

    var texts: [String] = []
    let history = [ChatTurn(role: .user, text: "placa anterior"), ChatTurn(role: .assistant, text: "{}")]
    // Larger than a pipe, so writing it must not block the app.
    let context = String(repeating: "x", count: 300_000)
    let response = try await claude.respond(to: ChatRequest(history: history, prompt: "CASE-memory", context: context, body: nil)) { text, _ in texts.append(text) }
    precondition(response.message == "Lista la caja ñ" && response.operations.first?.heightMm == 3 && texts.last == response.message, "\(texts)")
    _ = try await claude.respond(to: ChatRequest(history: [], prompt: "Hola", context: "{}", body: nil, model: "sonnet", effort: "high")) { _, _ in }
    precondition(count("answer high --model sonnet") == 1)
    let picture = pictureRequest()
    _ = try await claude.respond(to: picture) { _, _ in }
    precondition(count("image after " + picture.images[0].label) == 1)
    await fails(claude, "CASE-limit", .limitReached)
    await fails(claude, "CASE-busy", .overloaded)
    await fails(claude, "CASE-offline", .offline)
    await fails(claude, "CASE-die", .other("Claude Code se cerró inesperadamente. Inténtalo de nuevo."))
    await fails(claude, "CASE-runaway", .runaway("espacios sin fin"))
    try await wait { count("terminated") == 3 }
    try await cancels(claude)
    try await wait { count("terminated") == 4 }
    await fails(claude, "CASE-auth", .invalidCredentials)
    precondition(claude.connection == .disconnected)

    await claude.use(executable: URL(fileURLWithPath: "/bin/echo"))
    precondition(claude.connection == .unavailable("El archivo elegido no es Claude Code.") && claude.executable == fake)
    await claude.use(executable: old)
    guard case .unavailable(let reason) = claude.connection, reason.contains("2.1.7") else { fatalError("\(claude.connection)") }
    await claude.use(executable: fake)
    guard case .connected = claude.connection else { fatalError("\(claude.connection)") }
    await claude.disconnect()
    precondition(claude.connection == .disconnected)
    await claude.check()
    precondition(claude.connection == .disconnected, "The account survived disconnecting")
}

@MainActor
func checkChatProviders() async throws {
    try await checkClaude()
    try await checkChatGPT()
    try await checkClaudeCode()
    let body = UUID()
    let hole = AppleProvider.response(to: PartProposal(kind: .hole, diameterMm: 6, xMm: 10, yMm: 10), body: body)
    precondition(hole.operations.first?.target == body.uuidString && hole.operations.first?.axis == "+Z")
    let incomplete = AppleProvider.response(to: PartProposal(kind: .box, widthMm: 60, lengthMm: 40), body: nil)
    precondition(incomplete.operations.isEmpty && incomplete.message.contains("la altura"))
    print("Chat providers: streaming, cancellation, limits, credentials and process loss passed.")
}
