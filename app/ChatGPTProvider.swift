import AppKit

/// One `codex app-server` process. It speaks JSON lines over stdin and stdout.
@MainActor
private final class CodexServer {
    typealias Message = [String: Any]
    private let process = Process()
    private let input = Pipe()
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<Message, Error>] = [:]
    private var listeners: [String: AsyncThrowingStream<Message, Error>.Continuation] = [:]
    private(set) var alive = true

    static func environment(home: URL) -> [String: String] {
        let current = ProcessInfo.processInfo.environment
        // Nothing else is inherited, so API keys and personal Codex settings stay out.
        return current.filter { ["HOME", "USER", "TMPDIR", "LANG"].contains($0.key) }
            .merging(["PATH": "/usr/bin:/bin", "CODEX_HOME": home.path]) { $1 }
    }

    init(executable: URL, home: URL) throws {
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["app-server"]
        process.currentDirectoryURL = home
        process.environment = Self.environment(home: home)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Writing to a dead process must throw instead of killing Otriform.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let (chunks, feed) = AsyncStream<Data>.makeStream()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; feed.finish() } else { feed.yield(data) }
        }
        do { try process.run() } catch {
            output.fileHandleForReading.readabilityHandler = nil
            throw error
        }
        Task { [weak self] in
            var buffer = Data()
            for await chunk in chunks {
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 10) {
                    self?.receive(buffer[..<newline])
                    buffer = Data(buffer[(newline + 1)...])
                }
            }
            self?.stop()
        }
    }

    deinit { if process.isRunning { process.terminate() } }

    func stop() {
        guard alive else { return }
        alive = false
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        let failure = ChatFailure.other("Codex se cerró inesperadamente. Inténtalo de nuevo.")
        pending.values.forEach { $0.resume(throwing: failure) }
        pending = [:]
        listeners.values.forEach { $0.finish(throwing: failure) }
        listeners = [:]
    }

    private func receive(_ line: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: line)) as? Message else { return }
        if let method = message["method"] as? String {
            if let id = message["id"] {
                // Codex asks for approvals or tools this way. Otriform grants none.
                try? send(["id": id, "error": ["code": -32601, "message": "Otriform does not support \(method)"]])
            } else {
                let params = message["params"] as? Message
                listeners[params?["threadId"] as? String ?? ""]?.yield(message)
            }
        } else if let id = message["id"] as? Int, let waiter = pending.removeValue(forKey: id) {
            if let error = message["error"] as? Message {
                waiter.resume(throwing: ChatFailure.other("Codex: \(error["message"] as? String ?? "error desconocido")"))
            } else {
                waiter.resume(returning: message["result"] as? Message ?? [:])
            }
        }
    }

    private func send(_ message: Message) throws {
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: message) + Data([10]))
    }

    func notify(_ method: String) throws { try send(["method": method]) }

    @discardableResult
    func request(_ method: String, _ params: Message = [:]) async throws -> Message {
        guard alive else { throw ChatFailure.other("Codex no está en marcha.") }
        nextID += 1
        let id = nextID
        let timeout = Task { [weak self] in
            try await Task.sleep(for: .seconds(30))
            self?.pending.removeValue(forKey: id)?.resume(throwing: ChatFailure.other("Codex tardó demasiado en responder."))
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do { try send(["id": id, "method": method, "params": params]) }
            catch { pending.removeValue(forKey: id)?.resume(throwing: error) }
        }
    }

    /// Notifications of one thread. The empty string receives those without a thread.
    func events(of thread: String) -> AsyncThrowingStream<Message, Error> {
        let (stream, continuation) = AsyncThrowingStream<Message, Error>.makeStream()
        if alive { listeners[thread] = continuation } else { continuation.finish(throwing: ChatFailure.offline) }
        return stream
    }

    func close(thread: String) { listeners.removeValue(forKey: thread)?.finish() }
}

@MainActor
final class ChatGPTProvider: ChatProvider {
    private(set) var connection = ChatConnection.checking { didSet { if connection != oldValue { onConnectionChange?() } } }
    var onConnectionChange: (() -> Void)?
    private(set) var executable: URL?
    private(set) var models = [automatic]
    private static let automatic = ChatModel(id: "", name: "Automático", efforts: ["low", "medium", "high"])
    var openBrowser: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private let home: URL
    private let defaults: UserDefaults
    private var starting: Task<CodexServer, Error>?
    private var login: (id: String, server: CodexServer)?
    private var signingIn: Task<Void, Never>?
    /// The page the user has to finish, while `connection` is `.connecting`.
    private(set) var page: SignInPage? { didSet { onConnectionChange?() } }
    struct SignInPage: Equatable {
        let url: URL
        let code: String?
    }
    private static let executableKey = "codexExecutable"
    private static let bundled = "Contents/Resources/codex-cli/bin/codex"

    /// A file instead of launch arguments: Codex versions ignore unknown keys here and refuse them there.
    static let configuration = """
        web_search = "disabled"
        cli_auth_credentials_store = "auto"
        forced_login_method = "chatgpt"
        include_permissions_instructions = false
        include_environment_context = false
        [skills]
        include_instructions = false
        [skills.bundled]
        enabled = false
        [agents]
        enabled = false
        [analytics]
        enabled = false
        [features]

        """ + ["shell_tool", "unified_exec", "code_mode_host", "apps", "plugins", "remote_plugin", "browser_use",
               "browser_use_external", "in_app_browser", "computer_use", "image_generation", "view_image", "goals", "hooks",
               "memories", "skill_mcp_dependency_install", "tool_suggest", "sleep_tool", "workspace_dependencies",
               "unbounded_connection_retries"].map { "\($0) = false\n" }.joined()

    init(home: URL = .accountFolder("Codex"), executable: URL? = nil,
         defaults: UserDefaults = .standard) {
        self.home = home
        self.defaults = defaults
        let known = [defaults.string(forKey: Self.executableKey), "/Applications/ChatGPT.app/" + Self.bundled,
                     NSHomeDirectory() + "/Applications/ChatGPT.app/" + Self.bundled,
                     "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        self.executable = executable ?? known.compactMap { $0 }.first(where: FileManager.default.isExecutableFile)
            .map { URL(fileURLWithPath: $0) }
    }

    func use(executable chosen: URL) async {
        let url = chosen.pathExtension == "app" ? chosen.appending(path: Self.bundled) : chosen
        guard await Self.isCodex(url, home: home) else {
            connection = .unavailable("El archivo elegido no es Codex.")
            return
        }
        await stopServer()
        executable = url
        defaults.set(url.path, forKey: Self.executableKey)
        await check()
    }

    private static func isCodex(_ url: URL, home: URL) async -> Bool {
        let process = Process(), output = Pipe()
        process.executableURL = url
        process.arguments = ["--version"]
        process.environment = CodexServer.environment(home: home)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { process in
                let text = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
                continuation.resume(returning: process.terminationStatus == 0 && text.hasPrefix("codex"))
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if process.isRunning { process.terminate() } }
        }
    }

    private func server() async throws -> CodexServer {
        if let starting {
            let running = try? await starting.value
            if let running, running.alive { return running }
            if self.starting == starting { self.starting = nil }
            return try await server()
        }
        guard let executable else { throw ChatFailure.notConnected }
        let task = Task { [home] in
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
            try Data(Self.configuration.utf8).write(to: home.appending(path: "config.toml"), options: .atomic)
            let server = try CodexServer(executable: executable, home: home)
            do {
                try await server.request("initialize", [
                    "clientInfo": ["name": "otriform", "title": "Otriform", "version": "0.1.0"],
                    "capabilities": ["experimentalApi": true]
                ])
                try server.notify("initialized")
            } catch { server.stop(); throw error }
            return server
        }
        starting = task
        do { return try await task.value } catch {
            if starting == task { starting = nil }
            throw error
        }
    }

    private func stopServer() async {
        let task = starting
        starting = nil
        (try? await task?.value)?.stop()
    }

    func check() async {
        guard executable != nil else {
            connection = .unavailable("No se encontró Codex. Instala la app de ChatGPT o localiza Codex manualmente.")
            return
        }
        guard connection != .connecting else { return }
        connection = .checking
        await readAccount()
    }

    private func readAccount() async {
        do {
            let result = try await server().request("account/read", ["refreshToken": true])
            guard let account = result["account"] as? [String: Any], account["type"] as? String == "chatgpt" else {
                connection = .disconnected
                return
            }
            models = [Self.automatic] + (await readModels())
            let plan = (account["planType"] as? String).flatMap { $0 == "unknown" ? nil : $0.capitalized }
            connection = .connected([account["email"] as? String ?? "ChatGPT", plan].compactMap { $0 }.joined(separator: " · "))
        } catch { connection = .unavailable(error.localizedDescription) }
    }

    /// What the plan of the account offers. Without the list, Codex still chooses a model by itself.
    private func readModels() async -> [ChatModel] {
        let result = try? await server().request("model/list")
        return (result?["data"] as? [[String: Any]] ?? []).compactMap { model in
            guard let id = model["model"] as? String, let name = model["displayName"] as? String, model["hidden"] as? Bool != true else { return nil }
            let efforts = model["supportedReasoningEfforts"] as? [[String: Any]] ?? []
            // Codex has levels above these for long work with several agents, which Otriform does not allow.
            let single = ChatModel(id: id, name: name).efforts
            return ChatModel(id: id, name: name, efforts: efforts.compactMap { $0["reasoningEffort"] as? String }.filter(single.contains))
        }
    }

    /// Starts over when another sign-in is waiting. A code works even if the browser cannot reach this Mac.
    func connect(withCode: Bool = false) async {
        guard executable != nil else { await check(); return }
        cancelConnect()
        await signingIn?.value
        guard connection != .connecting else { return }
        connection = .connecting
        let task = Task { await signIn(withCode: withCode) }
        signingIn = task
        await task.value
    }

    private func signIn(withCode: Bool) async {
        do {
            let server = try await server()
            // cancelConnect may have run while Codex was starting.
            guard connection == .connecting else { return }
            let events = server.events(of: "")
            defer { server.close(thread: ""); login = nil; page = nil }
            let result = try await server.request("account/login/start", ["type": withCode ? "chatgptDeviceCode" : "chatgpt"])
            let code = result["userCode"] as? String
            guard let id = result["loginId"] as? String, withCode == (code != nil),
                  let url = (result[withCode ? "verificationUrl" : "authUrl"] as? String).flatMap(URL.init),
                  url.scheme == "https" else { throw ChatFailure.invalidResponse }
            guard connection == .connecting else {
                _ = try? await server.request("account/login/cancel", ["loginId": id])
                return
            }
            login = (id, server)
            page = SignInPage(url: url, code: code)
            openPage()
            for try await event in events where event["method"] as? String == "account/login/completed" {
                guard let params = event["params"] as? [String: Any], params["loginId"] as? String == id else { continue }
                guard connection == .connecting else { return }
                guard params["success"] as? Bool == true else {
                    throw ChatFailure.other("No se completó el inicio de sesión. " + (params["error"] as? String ?? ""))
                }
                await readAccount()
                return
            }
        } catch {
            if connection == .connecting { connection = .unavailable(error.localizedDescription) }
        }
    }

    func openPage() { if let page { openBrowser(page.url) } }

    func cancelConnect() {
        guard connection == .connecting else { return }
        connection = .disconnected
        guard let login else { return }
        // Codex does not always announce a cancelled login.
        login.server.close(thread: "")
        Task { try? await login.server.request("account/login/cancel", ["loginId": login.id]) }
    }

    func disconnect() async {
        cancelConnect()
        do {
            if executable != nil { try await server().request("account/logout") }
            connection = .disconnected
        } catch {
            connection = .unavailable("No se pudo cerrar la sesión de ChatGPT. \(error.localizedDescription)")
        }
        await stopServer()
    }

    func respond(to request: ChatRequest, onText: @escaping @MainActor (String, Int) -> Void) async throws -> ChatResponse {
        if case .connected = connection {} else { await check() }
        try Task.checkCancellation()
        guard case .connected = connection else {
            if case .unavailable(let reason) = connection { throw ChatFailure.other(reason) }
            throw ChatFailure.notConnected
        }
        let server = try await server()
        let started = try await server.request("thread/start", [
            "ephemeral": true, "environments": [Any](), "cwd": home.path, "sandbox": "read-only",
            "approvalPolicy": "never", "baseInstructions": ChatDesign.instructions
        ])
        guard let thread = (started["thread"] as? [String: Any])?["id"] as? String else { throw ChatFailure.invalidResponse }
        let events = server.events(of: thread)
        defer {
            server.close(thread: thread)
            Task { try? await server.request("thread/unsubscribe", ["threadId": thread]) }
        }
        try Task.checkCancellation()
        var options: [String: Any] = [
            "threadId": thread, "input": request.images.flatMap { [
                ["type": "text", "text": $0.label], ["type": "image", "url": "data:image/jpeg;base64," + $0.data.base64EncodedString()]
            ] } + [["type": "text", "text": try ChatDesign.transcript(for: request)]],
            // Codex starts at low, which leaves parts of the design out.
            "effort": request.effort, "outputSchema": ChatDesign.schema
        ]
        if !request.model.isEmpty { options["model"] = request.model }
        let turn = try await server.request("turn/start", options)
        guard let id = (turn["turn"] as? [String: Any])?["id"] as? String else { throw ChatFailure.invalidResponse }
        do {
            return try await answer(events, onText: onText)
        } catch {
            // In any other case the turn is already over.
            var unfinished = error is CancellationError
            if case .runaway = error as? ChatFailure { unfinished = true }
            if unfinished {
                Task { try? await server.request("turn/interrupt", ["threadId": thread, "turnId": id]) }
            }
            if error as? ChatFailure == .invalidCredentials { connection = .disconnected }
            throw error
        }
    }

    private func answer(_ events: AsyncThrowingStream<[String: Any], Error>,
                        onText: (String, Int) -> Void) async throws -> ChatResponse {
        var item = "", partial = ChatStream(), final: String?
        for try await event in events {
            guard let params = event["params"] as? [String: Any] else { continue }
            switch event["method"] as? String {
            case "item/agentMessage/delta":
                guard let delta = params["delta"] as? String, let source = params["itemId"] as? String else { continue }
                if source != item { item = source; partial = ChatStream() }
                if let shown = try partial.append(delta) { onText(shown.message, shown.operations) }
            case "item/completed":
                guard let done = params["item"] as? [String: Any], done["type"] as? String == "agentMessage",
                      done["delivery"] as? String != "async" else { continue }
                final = done["text"] as? String
            case "turn/completed":
                try Task.checkCancellation()
                let turn = params["turn"] as? [String: Any]
                if turn?["status"] as? String == "completed" {
                    guard let final else { throw ChatFailure.invalidResponse }
                    return try ChatResponse.decode(final)
                }
                throw Self.failure(turn?["error"] as? [String: Any])
            default: continue
            }
        }
        // Iteration ends quietly when the task is cancelled.
        throw CancellationError()
    }

    static func failure(_ error: [String: Any]?) -> ChatFailure {
        let detail = error?["codexErrorInfo"]
        let kind = detail as? String ?? (detail as? [String: Any])?.keys.first ?? ""
        if let status = ((detail as? [String: Any])?.values.first as? [String: Any])?["httpStatusCode"] as? Int {
            switch status {
            case 401: return .invalidCredentials
            case 402, 429: return .limitReached
            case 500...: return .overloaded
            default: break
            }
        }
        switch kind {
        case "unauthorized": return .invalidCredentials
        case "usageLimitExceeded", "rateLimitExceeded", "sessionBudgetExceeded": return .limitReached
        case _ where kind.hasSuffix("SpendLimitExceeded"): return .limitReached
        case "serverOverloaded", "policyCapacityUnavailable", "internalServerError": return .overloaded
        case "cyberPolicy", "bioPolicy", "misalignmentPolicyViolation": return .refused
        case "httpConnectionFailed", "responseStreamConnectionFailed", "responseStreamDisconnected",
             "responseTooManyFailedAttempts": return .offline
        default: return .other("ChatGPT no pudo responder. " + (error?["message"] as? String ?? ""))
        }
    }
}
