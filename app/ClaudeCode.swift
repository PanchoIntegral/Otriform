import AppKit

/// Claude with the user's plan, through the unmodified Claude Code they installed.
/// Claude Code signs in on Anthropic's page and keeps the account. Otriform must never read or relay a credential.
@MainActor
final class ClaudeCodeProvider: ChatProvider {
    private(set) var connection = ChatConnection.checking { didSet { if connection != oldValue { onConnectionChange?() } } }
    var onConnectionChange: (() -> Void)?
    private(set) var executable: URL?
    /// Names that Claude Code resolves to the latest version. The plan decides which ones answer.
    let models = [ChatModel(id: "", name: "Automático"), ChatModel(id: "fable", name: "Fable"), ChatModel(id: "opus", name: "Opus"),
                  ChatModel(id: "sonnet", name: "Sonnet"), ChatModel(id: "haiku", name: "Haiku")]
    private let home: URL
    private let defaults: UserDefaults
    private let candidates: [URL]
    private var login: Process?
    private var answering: Process?
    private var signingIn: Task<Void, Never>?
    private static let executableKey = "claudeExecutable"
    /// The oldest version whose sign-in and isolation options were tested.
    private static let minimum = "2.1.358"

    init(home: URL = .accountFolder("Claude"), candidates: [URL]? = nil,
         defaults: UserDefaults = .standard) {
        self.home = home
        self.defaults = defaults
        self.candidates = candidates ?? Self.installed()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.login?.terminate(); self?.answering?.terminate() }
        }
    }

    private static func installed() -> [URL] {
        let user = FileManager.default.homeDirectoryForCurrentUser
        let extensions = user.appending(path: ".vscode/extensions")
        let bundled = ((try? FileManager.default.contentsOfDirectory(at: extensions, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("anthropic.claude-code-") }
            .map { $0.appending(path: "resources/native-binary/claude") }
        return [user.appending(path: ".local/bin/claude"), URL(fileURLWithPath: "/opt/homebrew/bin/claude"),
                URL(fileURLWithPath: "/usr/local/bin/claude")] + bundled
    }

    // MARK: Process

    private func launch(_ executable: URL, _ arguments: [String], input: Data? = nil) throws -> (Process, AsyncStream<Data>) {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        // Claude Code tells the model its folder, so it gets one that says nothing about the user.
        process.currentDirectoryURL = URL(fileURLWithPath: "/var/empty")
        // Nothing else is inherited, so API keys and personal settings stay out.
        process.environment = ProcessInfo.processInfo.environment.filter { ["HOME", "USER", "TMPDIR", "LANG"].contains($0.key) }
            .merging(["PATH": "/usr/bin:/bin", "CLAUDE_CONFIG_DIR": home.path, "DISABLE_AUTOUPDATER": "1",
                      "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "CLAUDE_CODE_MAX_RETRIES": "2"]) { $1 }
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let (chunks, feed) = AsyncStream<Data>.makeStream()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; feed.finish() } else { feed.yield(data) }
        }
        do { try process.run() } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            throw error
        }
        if let input {
            let writer = stdin.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async { try? writer.write(contentsOf: input); try? writer.close() }
        }
        return (process, chunks)
    }

    private static func status(of process: Process) async -> Int32 {
        await withCheckedContinuation { done in
            DispatchQueue.global().async { process.waitUntilExit(); done.resume(returning: process.terminationStatus) }
        }
    }

    private func run(_ executable: URL, _ arguments: [String]) async throws -> (status: Int32, output: Data) {
        let (process, chunks) = try launch(executable, arguments, input: Data())
        let timeout = Task { try await Task.sleep(for: .seconds(30)); process.terminate() }
        defer { timeout.cancel() }
        var output = Data()
        for await chunk in chunks { output.append(chunk) }
        return (await Self.status(of: process), output)
    }

    // MARK: Account

    /// Old versions take `auth status` for a prompt, so nothing else runs before knowing the version.
    private func version(of url: URL) async -> String? {
        guard FileManager.default.isExecutableFile(atPath: url.path), let result = try? await run(url, ["--version"]),
              result.status == 0 else { return nil }
        let text = String(decoding: result.output, as: UTF8.self)
        return text.contains("(Claude Code)") ? text.split(separator: " ").first.map(String.init) : nil
    }

    private static func supported(_ version: String) -> Bool { version.compare(minimum, options: .numeric) != .orderedAscending }

    private func locate() async {
        let saved = defaults.string(forKey: Self.executableKey).map { URL(fileURLWithPath: $0) }
        var best: (url: URL, version: String)?
        for url in [saved].compactMap({ $0 }) + candidates {
            guard let version = await version(of: url), Self.supported(version) else { continue }
            if url == saved { best = (url, version); break }
            if best.map({ version.compare($0.version, options: .numeric) == .orderedDescending }) ?? true { best = (url, version) }
        }
        executable = best?.url
    }

    func use(executable url: URL) async {
        guard let version = await version(of: url) else {
            connection = .unavailable("El archivo elegido no es Claude Code.")
            return
        }
        guard Self.supported(version) else {
            connection = .unavailable("Claude Code \(version) es antiguo. Ejecuta «claude update» y vuelve a elegirlo.")
            return
        }
        cancelConnect()
        defaults.set(url.path, forKey: Self.executableKey)
        executable = url
        await check()
    }

    func check() async {
        guard connection != .connecting else { return }
        connection = .checking
        // An update of Claude Code can move it.
        if executable.map({ !FileManager.default.isExecutableFile(atPath: $0.path) }) ?? true { await locate() }
        guard executable != nil else {
            connection = .unavailable("No se encontró Claude Code \(Self.minimum) o posterior. Instálalo desde claude.com/claude-code o localízalo en los ajustes.")
            return
        }
        await readAccount()
    }

    private func readAccount() async {
        guard let executable else { return }
        do {
            let result = try await run(executable, ["auth", "status", "--json"])
            guard let account = try? JSONSerialization.jsonObject(with: result.output) as? [String: Any],
                  let signed = account["loggedIn"] as? Bool else { throw ChatFailure.invalidResponse }
            guard signed else { connection = .disconnected; return }
            let plan = (account["subscriptionType"] as? String)?.capitalized
            connection = .connected([account["email"] as? String ?? "Claude", plan].compactMap { $0 }.joined(separator: " · "))
        } catch { connection = .unavailable("No se pudo comprobar la cuenta de Claude. \(error.localizedDescription)") }
    }

    /// Claude Code opens the browser and waits for it. Calling this again starts over with a new page.
    func connect() async {
        if executable == nil { await check() }
        guard let executable else { return }
        cancelConnect()
        await signingIn?.value
        guard connection != .connecting else { return }
        connection = .connecting
        let task = Task {
            do {
                let (process, _) = try launch(executable, ["auth", "login", "--claudeai"])
                login = process
                let status = await Self.status(of: process)
                login = nil
                guard connection == .connecting else { return }
                guard status == 0 else { throw ChatFailure.other("No se completó el inicio de sesión en Claude. Inténtalo de nuevo.") }
                await readAccount()
            } catch { if connection == .connecting { connection = .unavailable(error.localizedDescription) } }
        }
        signingIn = task
        await task.value
    }

    func cancelConnect() {
        guard connection == .connecting else { return }
        connection = .disconnected
        login?.terminate()
    }

    func disconnect() async {
        cancelConnect()
        guard let executable else { return }
        let result = try? await run(executable, ["auth", "logout"])
        connection = result?.status == 0 ? .disconnected : .unavailable("No se pudo cerrar la sesión de Claude.")
    }

    // MARK: Answers

    /// No tools, settings, servers or saved sessions: Claude Code only writes the answer.
    static func arguments(for request: ChatRequest) throws -> [String] {
        let schema = try JSONSerialization.data(withJSONObject: ChatDesign.schema, options: [.sortedKeys, .withoutEscapingSlashes])
        return ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--setting-sources", "",
                "--strict-mcp-config", "--tools", "", "--disable-slash-commands", "--no-session-persistence", "--effort", request.effort,
                "--system-prompt", ChatDesign.instructions, "--json-schema", String(decoding: schema, as: UTF8.self)]
            + (request.model.isEmpty ? [] : ["--model", request.model])
            + (request.images.isEmpty ? [] : ["--input-format", "stream-json"])
    }

    private static func input(for request: ChatRequest) throws -> Data {
        let text = try ChatDesign.transcript(for: request)
        guard !request.images.isEmpty else { return Data(text.utf8) }
        let message: [String: Any] = ["role": "user", "content": ClaudeProvider.content(text, images: request.images)]
        return try JSONSerialization.data(withJSONObject: ["type": "user", "message": message]) + Data([10])
    }

    func respond(to request: ChatRequest, onText: @escaping @MainActor (String, Int) -> Void) async throws -> ChatResponse {
        if case .connected = connection {} else { await check() }
        try Task.checkCancellation()
        guard case .connected = connection, let executable else {
            if case .unavailable(let reason) = connection { throw ChatFailure.other(reason) }
            throw ChatFailure.notConnected
        }
        // The conversation goes through stdin: other programs can read arguments.
        let (process, chunks) = try launch(executable, Self.arguments(for: request), input: Self.input(for: request))
        answering = process
        defer {
            if process.isRunning { process.terminate() }
            if answering === process { answering = nil }
        }
        var buffer = Data(), partial = ChatStream(), problem: String?
        for await chunk in chunks {
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 10) {
                let line = (try? JSONSerialization.jsonObject(with: buffer[..<newline])) as? [String: Any] ?? [:]
                buffer = Data(buffer[(newline + 1)...])
                switch line["type"] as? String {
                case "stream_event":
                    let event = line["event"] as? [String: Any]
                    // The answer arrives as the input of a tool, again from the start when it broke the schema.
                    if (event?["content_block"] as? [String: Any])?["type"] as? String == "tool_use" { partial = ChatStream() }
                    if let piece = (event?["delta"] as? [String: Any])?["partial_json"] as? String,
                       let shown = try partial.append(piece) { onText(shown.message, shown.operations) }
                case "assistant": problem = line["error"] as? String ?? problem
                case "result":
                    if line["is_error"] as? Bool == true {
                        let failure = Self.failure(problem, status: line["api_error_status"] as? Int, text: line["result"] as? String ?? "")
                        if failure == .invalidCredentials { connection = .disconnected }
                        throw failure
                    }
                    guard let answer = line["structured_output"] else { throw ChatFailure.invalidResponse }
                    return try ChatResponse.decode(String(decoding: JSONSerialization.data(withJSONObject: answer), as: UTF8.self))
                default: continue
                }
            }
        }
        try Task.checkCancellation()
        throw ChatFailure.other("Claude Code se cerró inesperadamente. Inténtalo de nuevo.")
    }

    static func failure(_ kind: String?, status: Int?, text: String) -> ChatFailure {
        switch (kind, status) {
        case ("authentication_failed", _), (_, 401): .invalidCredentials
        case ("rate_limit", _), ("billing_error", _), (_, 402), (_, 429): .limitReached
        case (_, .some(500...)): .overloaded
        case ("server_error", nil): .offline
        default: .other("Claude no pudo responder. " + text)
        }
    }
}
