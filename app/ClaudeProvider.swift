import Foundation
import Security

@MainActor
final class ClaudeProvider: ChatProvider {
    private(set) var connection = ChatConnection.checking { didSet { if connection != oldValue { onConnectionChange?() } } }
    var onConnectionChange: (() -> Void)?
    let models = [ChatModel(id: "claude-opus-5-6", name: "Opus 5.6"), ChatModel(id: "claude-fable-5-2", name: "Fable 5.2"),
                  ChatModel(id: "claude-sonnet-5-6", name: "Sonnet 5.6"), ChatModel(id: "claude-haiku-5-5", name: "Haiku 5.5")]
    private let session: URLSession
    private let service: String
    private var enforcingSchema = true
    private static let api = URL(string: "https://api.anthropic.com/v1/")!

    init(session: URLSession = .shared, service: String = "local.otriform.cad.anthropic") {
        self.session = session
        self.service = service
    }

    // MARK: Keychain

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"]
    }

    private func savedKey() throws -> String? {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Self.keychainFailure(status) }
        return String(decoding: data, as: UTF8.self)
    }

    private func save(_ key: String) throws {
        let value: [CFString: Any] = [kSecValueData: Data(key.utf8),
                                      kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(value) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Self.keychainFailure(status) }
    }

    private static func keychainFailure(_ status: OSStatus) -> ChatFailure {
        .other("El Llavero no permitió la operación. " + (SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"))
    }

    // MARK: Account

    private func verify(_ key: String) async {
        do {
            let (bytes, response) = try await session.bytes(for: Self.request("models?limit=1", key: key))
            try await Self.validate(response, bytes)
            connection = .connected("Clave personal de API")
        } catch { connection = .unavailable(Self.translate(error).localizedDescription) }
    }

    func check() async {
        guard connection != .connecting else { return }
        connection = .checking
        do {
            guard let key = try savedKey() else { connection = .disconnected; return }
            await verify(key)
        } catch { connection = .unavailable(error.localizedDescription) }
    }

    func connect(key: String) async {
        guard connection != .connecting else { return }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // The key travels in a header, where only visible ASCII is safe.
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            connection = .unavailable("La clave no tiene un formato válido.")
            return
        }
        connection = .connecting
        await verify(key)
        guard case .connected = connection else { return }
        do { try save(key) } catch { connection = .unavailable(error.localizedDescription) }
    }

    func disconnect() async {
        let status = SecItemDelete(item as CFDictionary)
        connection = [errSecSuccess, errSecItemNotFound].contains(status)
            ? .disconnected : .unavailable(Self.keychainFailure(status).localizedDescription)
    }

    // MARK: Messages

    private static func request(_ path: String, key: String) -> URLRequest {
        var request = URLRequest(url: URL(string: path, relativeTo: api)!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return request
    }

    /// A plain text, or blocks when images go before it. Claude Code takes the same format.
    static func content(_ text: String, images: [ChatAttachment]) -> Any {
        guard !images.isEmpty else { return text }
        return images.flatMap { image -> [[String: Any]] in
            [["type": "text", "text": image.label],
             ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image.data.base64EncodedString()]]]
        } + [["type": "text", "text": text]]
    }

    private static func body(_ request: ChatRequest, enforcingSchema: Bool) throws -> Data {
        // The API rejects empty messages and conversations that open with the assistant.
        let history = request.history.filter { !$0.text.isEmpty }.drop { $0.role == .assistant }
        let messages: [[String: Any]] = history.map { ["role": $0.role.rawValue, "content": $0.text] }
            + [["role": "user", "content": content(ChatDesign.prompt(for: request), images: request.images)]]
        var system = ChatDesign.instructions
        var output: [String: Any] = ["effort": request.effort]
        if enforcingSchema { output["format"] = ["type": "json_schema", "schema": ChatDesign.schema] }
        else {
            let schema = try JSONSerialization.data(withJSONObject: ChatDesign.schema, options: [.sortedKeys, .withoutEscapingSlashes])
            system += "\n\nResponde solo con el objeto JSON, sin texto ni marcas alrededor. Debe cumplir este esquema:\n"
                + String(decoding: schema, as: UTF8.self)
        }
        let model = request.model.isEmpty ? "claude-opus-5-6" : request.model
        var body: [String: Any] = [
            "model": model, "max_tokens": 64000, "stream": true,
            "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
            "messages": messages,
            "output_config": output
        ]
        // The API has no fallback model for Haiku.
        if model != "claude-haiku-5-5" { body["fallbacks"] = "default" }
        // Sorted keys keep the prompt cache valid and make "message" stream before "operations".
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    func respond(to request: ChatRequest, onText: @escaping @MainActor (String, Int) -> Void) async throws -> ChatResponse {
        guard let key = try savedKey() else { connection = .disconnected; throw ChatFailure.notConnected }
        var http = Self.request("messages", key: key)
        http.httpMethod = "POST"
        http.setValue("application/json", forHTTPHeaderField: "content-type")
        http.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        do {
            do {
                return try await send(&http, request, onText: onText)
            } catch ChatFailure.other(let reason) where enforcingSchema && reason.localizedCaseInsensitiveContains("schema") {
                // The API caps how complex an enforced schema can be. Otriform validates every operation anyway.
                enforcingSchema = false
                return try await send(&http, request, onText: onText)
            }
        } catch {
            let failure = Task.isCancelled ? CancellationError() : Self.translate(error)
            if failure as? ChatFailure == .invalidCredentials {
                connection = .unavailable(failure.localizedDescription)
            }
            throw failure
        }
    }

    private func send(_ http: inout URLRequest, _ request: ChatRequest,
                      onText: @escaping @MainActor (String, Int) -> Void) async throws -> ChatResponse {
        http.httpBody = try Self.body(request, enforcingSchema: enforcingSchema)
        let (bytes, response) = try await session.bytes(for: http)
        try await Self.validate(response, bytes)
        return try await Self.answer(bytes, onText: onText)
    }

    private static func answer(_ bytes: URLSession.AsyncBytes,
                               onText: @MainActor (String, Int) -> Void) async throws -> ChatResponse {
        var answer = ChatStream(), stop: String?
        for try await line in bytes.lines where line.hasPrefix("data:") {
            guard let event = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any]
            else { throw ChatFailure.invalidResponse }
            let delta = event["delta"] as? [String: Any]
            switch event["type"] as? String {
            case "content_block_start":
                // The JSON is always in the last text block.
                if (event["content_block"] as? [String: Any])?["type"] as? String == "text" { answer = ChatStream() }
            case "content_block_delta":
                guard let piece = delta?["text"] as? String else { continue }
                do {
                    if let shown = try answer.append(piece) { onText(shown.message, shown.operations) }
                } catch { bytes.task.cancel(); throw error }
            case "message_delta": stop = delta?["stop_reason"] as? String ?? stop
            case "error":
                let error = event["error"] as? [String: Any]
                throw failure(type: error?["type"] as? String, message: error?["message"] as? String)
            case "message_stop":
                switch stop {
                case "end_turn": return try ChatResponse.decode(answer.json)
                case "refusal": throw ChatFailure.refused
                case "max_tokens": throw ChatFailure.other("La respuesta superó la longitud máxima. Pide la pieza por partes.")
                default: throw ChatFailure.invalidResponse // includes schema_enforcement_failed
                }
            default: continue
            }
        }
        throw ChatFailure.offline
    }

    // MARK: Errors

    private static func validate(_ response: URLResponse, _ bytes: URLSession.AsyncBytes) async throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 200 else { return }
        var data = Data()
        for try await byte in bytes.prefix(65536) { data.append(byte) }
        let error = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? [String: Any]
        let types = [401: "authentication_error", 402: "billing_error", 403: "permission_error", 429: "rate_limit_error"]
        // The body says more than the status, but a proxy may answer without one.
        let type = error?["type"] as? String ?? types[status] ?? (status >= 500 ? "api_error" : nil)
        if String(decoding: data, as: UTF8.self).contains("schema_compilation_rate_limit_exceeded") { throw ChatFailure.overloaded }
        throw failure(type: type, message: error?["message"] as? String ?? "HTTP \(status)")
    }

    private static func failure(type: String?, message: String?) -> ChatFailure {
        switch type {
        case "authentication_error": .invalidCredentials
        case "billing_error", "rate_limit_error": .limitReached
        case "permission_error": .other("La clave no tiene permiso para usar este modelo.")
        case "api_error", "overloaded_error", "timeout_error": .overloaded
        default: .other("Claude rechazó la solicitud. \(message ?? "")")
        }
    }

    private static func translate(_ error: Error) -> Error {
        guard let error = error as? URLError else { return error }
        return error.code == .cancelled ? CancellationError() : ChatFailure.offline
    }
}
