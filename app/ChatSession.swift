import SwiftUI

@MainActor
final class ChatSession: ObservableObject {
    struct Proposal: Codable, Equatable {
        enum Status: String, Codable { case pending, applied, discarded, expired, stale }
        let id: UUID
        let changes: [String]
        let expires: Date
        var status: Status
    }

    struct Message: Codable, Identifiable, Equatable {
        enum State: String, Codable { case streaming, complete, stopped, failed }
        let id: UUID
        let role: ChatTurn.Role
        var text: String
        var operations = 0
        var state = State.complete
        var issue: String?
        var proposal: Proposal?
        /// Who answered, for the user to read.
        var author: String?
        /// The first question after reopening a saved conversation, when the part may be another one.
        var resumes = false
        /// Optional because the first saved conversations lack it.
        var attachments: [ChatAttachment]?
    }

    static let maxLength = 4000
    private static let kindKey = "chat.provider", effortKey = "chat.effort"

    @Published var kind: ChatProviderKind {
        didSet { defaults.set(kind.rawValue, forKey: Self.kindKey) }
    }
    @Published private var chosenModels: [ChatProviderKind: String] = [:]
    @Published private var chosenEffort: String
    @Published var input = ""
    /// What goes with the next message.
    @Published private(set) var attachments: [ChatAttachment] = []
    @Published private(set) var attaching = false
    @Published var attachmentIssue: String?
    @Published private(set) var messages: [Message] = []
    @Published private(set) var generating = false
    @Published var askingConsent = false
    /// Saved conversations, newest first.
    @Published private(set) var chats: [ChatArchive.Entry] = []
    @Published var archiveIssue: String?
    @Published private(set) var chatID = UUID()
    private var date = Date()
    private var resumed = false
    private let archive: ChatArchive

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
         override: (any ChatProvider)? = nil, defaults: UserDefaults = .standard, archive: ChatArchive = ChatArchive()) {
        self.archive = archive
        self.store = store
        self.chatGPT = chatGPT ?? ChatGPTProvider()
        self.claude = claude ?? ClaudeCodeProvider()
        self.claudeKey = claudeKey ?? ClaudeProvider()
        self.apple = apple ?? AppleProvider()
        self.override = override
        self.defaults = defaults
        kind = defaults.string(forKey: Self.kindKey).flatMap(ChatProviderKind.init) ?? .chatGPT
        chosenEffort = defaults.string(forKey: Self.effortKey) ?? "medium"
        for kind in ChatProviderKind.allCases {
            chosenModels[kind] = defaults.string(forKey: Self.modelKey(kind))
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

    /// Checks the accounts the user already works with, so that their models can be picked right away.
    func checkKnownConnections() {
        for kind in ChatProviderKind.allCases
        where kind == self.kind || !kind.isExternal || defaults.bool(forKey: consentKey(kind)) { checkConnection(of: kind) }
    }

    // MARK: Model

    private static func modelKey(_ kind: ChatProviderKind) -> String { "chat.model." + kind.rawValue }

    func models(of kind: ChatProviderKind) -> [ChatModel] { provider(kind).models }

    /// A model that the plan no longer offers gives way to the first one.
    var model: ChatModel {
        let models = models(of: kind)
        return models.first { $0.id == chosenModels[kind] } ?? models[0]
    }

    func use(_ model: ChatModel, of kind: ChatProviderKind) {
        chosenModels[kind] = model.id
        defaults.set(model.id, forKey: Self.modelKey(kind))
        self.kind = kind
    }

    var effort: String {
        get { [chosenEffort, "medium"].first(where: model.efforts.contains) ?? model.efforts.first ?? "medium" }
        set { chosenEffort = newValue; defaults.set(newValue, forKey: Self.effortKey) }
    }

    // MARK: Saved conversations

    var title: String { Self.title(of: messages) }

    private static func title(of messages: [Message]) -> String {
        guard let first = messages.first else { return "" }
        return String(first.text.split(whereSeparator: \.isNewline).first?.prefix(80) ?? first.attachments?.first?.name.prefix(80) ?? "")
    }

    func loadChats() { chats = archive.entries() }

    private func save() {
        guard !messages.isEmpty else { return }
        do {
            try archive.write(SavedChat(id: chatID, title: title, date: date, messages: messages, answers: answers))
            chats.removeAll { $0.id == chatID }
            chats.append(.init(id: chatID, title: title, date: date))
            chats.sort { $0.date > $1.date }
        } catch { archiveIssue = "No se pudo guardar la conversación. \(error.localizedDescription)" }
    }

    func open(_ id: UUID) {
        guard id != chatID else { return }
        do {
            let chat = try archive.read(id), draft = (input, attachments)
            reset()
            (input, attachments) = draft
            chatID = id
            date = chat.date
            answers = chat.answers
            resumed = true
            messages = chat.messages.map { message in
                var message = message
                // Nothing keeps working on it after the app closed.
                if message.state == .streaming { message.state = .stopped }
                if message.proposal?.status == .pending { message.proposal?.status = .expired }
                return message
            }
        } catch { archiveIssue = "No se pudo abrir la conversación. \(error.localizedDescription)" }
    }

    func delete(_ id: UUID) {
        if id == chatID { reset() }
        do {
            try archive.delete(id)
            chats.removeAll { $0.id == id }
        } catch { archiveIssue = "No se pudo eliminar la conversación. \(error.localizedDescription)" }
    }

    // MARK: Attachments

    func attach(_ urls: [URL]) {
        attach { room in
            // One unreadable file does not hold back the others.
            var files: [ChatAttachment] = [], notices: [String] = []
            for url in urls {
                guard files.count < room else {
                    notices.append("Cada mensaje admite \(ChatAttachment.limit) adjuntos. El resto no se añadió.")
                    break
                }
                do {
                    let (new, notice) = try ChatAttachment.read(url, room: room - files.count)
                    files += new
                    if let notice { notices.append(notice) }
                } catch { notices.append(error.localizedDescription) }
            }
            return (files, notices)
        }
    }

    func attach(image data: Data) {
        attach { room in
            guard room > 0 else { return ([], ["Cada mensaje admite \(ChatAttachment.limit) adjuntos."]) }
            guard let image = ChatAttachment.image(from: data) else { return ([], ["No se pudo leer la imagen pegada."]) }
            return ([ChatAttachment(id: UUID(), name: "Imagen pegada", kind: .image, data: image)], [])
        }
    }

    private func attach(_ read: @escaping @Sendable (Int) -> (files: [ChatAttachment], notices: [String])) {
        guard !attaching else { return }
        attaching = true
        let room = ChatAttachment.limit - attachments.count, chat = chatID
        Task {
            var (files, notices) = await Task.detached { read(room) }.value
            attaching = false
            // The user may have moved to another conversation while a large file was read.
            guard chat == chatID else { return }
            var space = ChatAttachment.maxText - attachments.filter { $0.kind == .text }.reduce(0) { $0 + $1.data.count }
            files.removeAll { file in
                guard file.kind == .text else { return false }
                space -= file.data.count
                if space < 0 { notices.append("«\(file.name)» no cabe: los archivos de texto de un mensaje suman \(ChatAttachment.maxText) caracteres como máximo.") }
                return space < 0
            }
            attachments += files
            if !notices.isEmpty { attachmentIssue = notices.joined(separator: "\n") }
        }
    }

    func detach(_ id: UUID) { attachments.removeAll { $0.id == id } }

    /// The local model only reads a sentence.
    var refusesAttachments: Bool { !kind.isExternal && !attachments.isEmpty }

    var canSend: Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return !generating && !attaching && !refusesAttachments && text.count <= Self.maxLength && !(text.isEmpty && attachments.isEmpty)
    }

    /// Whether this message would send files, now or from earlier in the conversation.
    var sendsFiles: Bool { !attachments.isEmpty || messages.contains { $0.attachments?.isEmpty == false } }

    private func consentKey(_ kind: ChatProviderKind) -> String { "chat.consent." + kind.rawValue }
    private func filesConsentKey(_ kind: ChatProviderKind) -> String { "chat.consent.files." + kind.rawValue }

    func allowSending() {
        defaults.set(true, forKey: consentKey(kind))
        if sendsFiles { defaults.set(true, forKey: filesConsentKey(kind)) }
        askingConsent = false
        send()
    }

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        guard !kind.isExternal || defaults.bool(forKey: consentKey(kind)) && (!sendsFiles || defaults.bool(forKey: filesConsentKey(kind))) else {
            askingConsent = true
            return
        }
        resolve(approve: false)
        let snapshot = store.chatSnapshot, selected = store.selectionIDs
        let question = Message(id: UUID(), role: .user, text: text, resumes: resumed, attachments: attachments.isEmpty ? nil : attachments), model = model
        let history = history()
        let images = (messages.suffix(history.count) + [question]).flatMap { $0.attachments ?? [] }.filter { $0.kind == .image && !$0.data.isEmpty }
        var request = ChatRequest(history: history, prompt: Self.prompt(question, after: messages.last), context: store.chatContext,
                                  body: selected.count == 1 && store.bodies.contains { $0.id == selected[0] }
                                      ? selected[0] : nil, model: model.id, effort: effort,
                                  images: images.suffix(ChatAttachment.limit))
        let provider = provider(kind), id = UUID()
        // The local model interprets one operation and cannot use the explanation of an error.
        let corrections = kind.isExternal ? 2 : 0
        messages.append(question)
        messages.append(Message(id: id, role: .assistant, text: "", state: .streaming,
                                author: model.name == kind.rawValue ? model.name : "\(kind.rawValue) · \(model.name)"))
        input = ""
        attachments = []
        resumed = false
        date = .now
        save()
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
                        var again = request
                        again.prompt += """
                            \n[Otriform: tu respuesta anterior se cortó porque no terminaba (\(how)). Responde con JSON compacto, \
                            números de tres decimales como máximo y la pieza completa.]
                            """
                        response = try await provider.respond(to: again, onText: show)
                    }
                    guard let self, let problem = await self.receive(response, for: id, from: snapshot),
                          attempt < corrections, self.current == id, self.store.chatSnapshot == snapshot,
                          !self.store.hasProposal, !self.store.busy else { break }
                    self.update(id) { $0.issue = nil; $0.state = .streaming }
                    request.history += [ChatTurn(role: .user, text: request.prompt),
                                        ChatTurn(role: .assistant, text: Self.json(response))]
                    request.prompt = """
                        [Otriform: la propuesta no es válida y el usuario no la ha visto. \(problem) Corrige la causa y envía \
                        la propuesta completa. Si no tiene solución, explícalo y deja operations vacía.]
                        """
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
        save()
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
        chatID = UUID()
        resumed = false
        input = ""
        attachments = []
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
        save()
    }

    private static func prompt(_ question: Message, after previous: Message?) -> String {
        (question.resumes ? """
            [Otriform: el usuario retoma una conversación guardada. La pieza puede ser otra o haber cambiado: \
            solo vale el estado CAD actual.]\n
            """ : "") + note(on: previous) + question.text
            + (question.attachments ?? []).map(\.note).joined()
    }

    /// Tells the model what became of its previous answer.
    private static func note(on message: Message?) -> String {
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
            let pair = [ChatTurn(role: .user, text: Self.prompt(question, after: previous)),
                        ChatTurn(role: .assistant, text: Self.json(response))]
            size += pair[0].text.count + pair[1].text.count
            guard pairs.count < 20, size <= 60000 else { break }
            pairs.append(pair)
        }
        return pairs.reversed().flatMap { $0 }
    }
}
