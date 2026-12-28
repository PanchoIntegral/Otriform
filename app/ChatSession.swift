import SwiftUI

@MainActor
final class ChatSession: ObservableObject {
    struct Proposal: Equatable {
        enum Status { case pending, applied, discarded, expired, stale }
        let id: UUID
        let changes: [String]
        let expires: Date
        var status: Status
    }

    struct Message: Identifiable, Equatable {
        enum State: Equatable { case streaming, complete, stopped, failed }
        let id: UUID
        let role: ChatTurn.Role
        var text: String
        var operations = 0
        var state = State.complete
        var issue: String?
        var proposal: Proposal?
    }

    static let maxLength = 4000
    private static let kindKey = "chat.provider"

    @Published var kind: ChatProviderKind {
        didSet { defaults.set(kind.rawValue, forKey: Self.kindKey) }
    }
    @Published var input = ""
    @Published private(set) var messages: [Message] = []
    @Published private(set) var generating = false
    @Published var askingConsent = false

    let chatGPT: ChatGPTProvider
    let claude: ClaudeCodeProvider
    let claudeKey: ClaudeProvider
    let apple: AppleProvider
    private let override: (any ChatProvider)?
    private let store: Workspace
    private let defaults: UserDefaults
    /// Identifies the answer in progress. Late results compare it before touching anything.
    private var current: UUID?
    private var task: Task<Void, Never>?
    private var answers: [UUID: ChatResponse] = [:]

    var connection: ChatConnection { connection(of: kind) }

    init(store: Workspace, chatGPT: ChatGPTProvider? = nil, claude: ClaudeCodeProvider? = nil,
         claudeKey: ClaudeProvider? = nil, apple: AppleProvider? = nil,
         override: (any ChatProvider)? = nil, defaults: UserDefaults = .standard) {
        self.store = store
        self.chatGPT = chatGPT ?? ChatGPTProvider()
        self.claude = claude ?? ClaudeCodeProvider()
        self.claudeKey = claudeKey ?? ClaudeProvider()
        self.apple = apple ?? AppleProvider()
        self.override = override
        self.defaults = defaults
        kind = defaults.string(forKey: Self.kindKey).flatMap(ChatProviderKind.init) ?? .chatGPT
        for kind in ChatProviderKind.allCases {
            provider(kind).onConnectionChange = { [weak self] in self?.objectWillChange.send() }
        }
        store.onChatPlanEnd = { [weak self] id, status in self?.finish(plan: id, status) }
        store.onDocumentReplaced = { [weak self] in self?.reset() }
    }

    private func provider(_ kind: ChatProviderKind) -> any ChatProvider {
        if let override { return override }
        switch kind {
        case .chatGPT: return chatGPT
        case .claude: return claude
        case .claudeKey: return claudeKey
        case .apple: return apple
        }
    }

    func connection(of kind: ChatProviderKind) -> ChatConnection { provider(kind).connection }

    /// Reads the account once. Later checks are explicit or part of an answer.
    func checkConnection(of kind: ChatProviderKind) {
        guard connection(of: kind) == .checking else { return }
        Task { await provider(kind).check() }
    }

    private func consentKey(_ kind: ChatProviderKind) -> String { "chat.consent." + kind.rawValue }

    func allowSending() {
        defaults.set(true, forKey: consentKey(kind))
        askingConsent = false
        send()
    }

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !generating, !text.isEmpty, text.count <= Self.maxLength else { return }
        guard !kind.isExternal || defaults.bool(forKey: consentKey(kind)) else {
            askingConsent = true
            return
        }
        resolve(approve: false)
        let snapshot = store.chatSnapshot, selected = store.selectionIDs
        var request = ChatRequest(history: history(), prompt: note(on: messages.last) + text, context: store.chatContext,
                                  body: selected.count == 1 && store.bodies.contains { $0.id == selected[0] }
                                      ? selected[0] : nil)
        let provider = provider(kind), id = UUID()
        // The local model interprets one operation and cannot use the explanation of an error.
        let corrections = kind.isExternal ? 2 : 0
        messages.append(Message(id: UUID(), role: .user, text: text))
        messages.append(Message(id: id, role: .assistant, text: "", state: .streaming))
        input = ""
        generating = true
        current = id
        task = Task { [weak self] in
            do {
                let show: @MainActor (String, Int) -> Void = { text, operations in
                    self?.update(id) { $0.text = text; $0.operations = operations }
                }
                var restarted = false
                for attempt in 0...corrections {
                    let response: ChatResponse
                    do { response = try await provider.respond(to: request, onText: show) }
                    catch ChatFailure.runaway(let how) where !restarted {
                        restarted = true
                        self?.update(id) { $0.text = ""; $0.operations = 0 }
                        response = try await provider.respond(to: ChatRequest(history: request.history, prompt: request.prompt + """
                            \n[Otriform: tu respuesta anterior se cortó porque no terminaba (\(how)). Responde con JSON compacto, \
                            números de tres decimales como máximo y la pieza completa.]
                            """, context: request.context, body: request.body), onText: show)
                    }
                    guard let self, let problem = await self.receive(response, for: id, from: snapshot),
                          attempt < corrections, self.current == id, self.store.chatSnapshot == snapshot,
                          !self.store.hasProposal, !self.store.busy else { break }
                    self.update(id) { $0.issue = nil; $0.state = .streaming }
                    let turns = [ChatTurn(role: .user, text: request.prompt),
                                 ChatTurn(role: .assistant, text: Self.json(response))]
                    request = ChatRequest(history: request.history + turns, prompt: """
                        [Otriform: la propuesta no es válida y el usuario no la ha visto. \(problem) Corrige la causa y envía \
                        la propuesta completa. Si no tiene solución, explícalo y deja operations vacía.]
                        """, context: request.context, body: request.body)
                }
            } catch is CancellationError {
                self?.update(id) { $0.state = .stopped }
            } catch {
                self?.update(id) { $0.state = .failed; $0.issue = error.localizedDescription }
            }
            self?.end(id)
        }
    }

    /// Changes the answer in progress, and nothing once it was stopped or the conversation was reset.
    private func update(_ id: UUID, _ change: (inout Message) -> Void) {
        guard current == id, let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private func end(_ id: UUID) {
        guard current == id else { return }
        current = nil
        task = nil
        generating = false
    }

    /// Returns why the operations cannot be used, if that is the case.
    private func receive(_ response: ChatResponse, for id: UUID, from snapshot: ChatSnapshot) async -> String? {
        guard current == id else { return nil }
        var problem: String?
        answers[id] = response
        update(id) { $0.text = response.message }
        if !response.operations.isEmpty {
            do {
                let (plan, changes) = try await store.proposeChat(response.operations, title: response.title, from: snapshot)
                guard current == id else { store.resolveChat(plan.id, approve: false); return nil }
                update(id) {
                    $0.proposal = Proposal(id: plan.id, changes: changes, expires: plan.expires,
                                           status: store.chatPlan == plan ? .pending : .stale)
                }
            } catch {
                problem = error.localizedDescription
                update(id) { $0.issue = problem }
            }
        }
        update(id) { $0.state = .complete }
        return problem
    }

    func stop() {
        guard let id = current else { return }
        update(id) { $0.state = .stopped }
        task?.cancel()
        end(id)
    }

    func reset() {
        stop()
        resolve(approve: false)
        messages = []
        answers = [:]
        input = ""
        askingConsent = false
    }

    func resolve(approve: Bool) {
        guard let proposal = messages.last(where: { $0.proposal?.status == .pending })?.proposal else { return }
        store.resolveChat(proposal.id, approve: approve)
    }

    private func finish(plan: UUID, _ status: ChatPlan.Status) {
        guard let index = messages.firstIndex(where: { $0.proposal?.id == plan }) else { return }
        messages[index].proposal?.status = switch status {
        case .applied: .applied
        case .discarded: .discarded
        case .expired: .expired
        case .stale: .stale
        }
    }

    /// Tells the model what became of its previous answer.
    private func note(on message: Message?) -> String {
        guard let message, message.role == .assistant else { return "" }
        let outcome: String
        switch message.proposal?.status {
        case .applied: outcome = "el usuario aplicó la propuesta anterior y ya forma parte del estado CAD."
        case .discarded: outcome = "el usuario no aplicó la propuesta anterior."
        case .expired: outcome = "la propuesta anterior caducó sin aplicarse."
        case .stale: outcome = "la propuesta anterior quedó obsoleta sin aplicarse."
        case .pending: outcome = "la propuesta anterior sigue sin aplicarse."
        case nil:
            if message.state == .stopped { outcome = "el usuario detuvo la respuesta anterior." }
            else if let issue = message.issue { outcome = "la respuesta anterior no se pudo usar. \(issue)" }
            else { return "" }
        }
        return "[Otriform: \(outcome)]\n"
    }

    private static func json(_ response: ChatResponse) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(response)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Whole user and assistant pairs, newest first until the limits.
    private func history() -> [ChatTurn] {
        var pairs: [[ChatTurn]] = [], size = 0
        for index in stride(from: messages.count - 2, through: 0, by: -2) {
            let question = messages[index], answer = messages[index + 1]
            let previous = index > 0 ? messages[index - 1] : nil
            let response = answers[answer.id] ?? ChatResponse(message: answer.text, operations: [])
            let pair = [ChatTurn(role: .user, text: note(on: previous) + question.text),
                        ChatTurn(role: .assistant, text: Self.json(response))]
            size += pair[0].text.count + pair[1].text.count
            guard pairs.count < 20, size <= 60000 else { break }
            pairs.append(pair)
        }
        return pairs.reversed().flatMap { $0 }
    }
}
