import AppKit
import SwiftUI

struct ChatView: View {
    @ObservedObject var session: ChatSession
    @State private var settings = false
    @State private var listing = false
    @State private var dropping = false
    @FocusState private var writing: Bool

    static let maxLength = 4000
    private var connected: Bool {
        if case .connected = session.connection { true } else { false }
    }

    private var canSend: Bool {
        connected && session.canSend
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if session.messages.isEmpty { start } else { conversation }
            if !connected { connectionNotice }
            composer
        }
        .frame(minWidth: 300, idealWidth: 340, maxWidth: 420, maxHeight: .infinity)
        .onChange(of: session.kind, initial: true) { session.checkConnection(of: session.kind) }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            session.attach(files)
            return !files.isEmpty
        } isTargeted: {
            dropping = $0
            // A text field being edited would take the file itself and write its path.
            if $0 { writing = false }
        }
        .overlay {
            if dropping {
                Label("Suelta para adjuntar", systemImage: "paperclip").font(.headline)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.regularMaterial)
                    .allowsHitTesting(false)
            }
        }
        .background(ImagePaste(active: writing) { session.attach($0) } onImage: { session.attach(image: $0) })
        .alert("Adjuntos", isPresented: Binding(get: { session.attachmentIssue != nil }, set: { if !$0 { session.attachmentIssue = nil } })) {
            Button("Aceptar") {}
        } message: { Text(session.attachmentIssue ?? "") }
        .onAppear {
            session.loadChats()
            session.checkKnownConnections()
        }
        .alert("Conversaciones", isPresented: Binding(get: { session.archiveIssue != nil }, set: { if !$0 { session.archiveIssue = nil } })) {
            Button("Aceptar") {}
        } message: { Text(session.archiveIssue ?? "") }
        .sheet(isPresented: $settings) { ChatSettings(session: session) }
        .alert("¿Enviar datos a \(session.kind.rawValue)?", isPresented: $session.askingConsent) {
            Button("Enviar") { session.allowSending() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("""
                Otriform enviará a \(session.kind == .chatGPT ? "OpenAI" : "Anthropic") los mensajes de esta conversación\
                \(session.sendsFiles ? ", sus archivos adjuntos" : "") y los datos de la pieza: operaciones, dimensiones y selección. No envía el archivo del proyecto.
                """)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(session.messages.isEmpty ? "Chats" : session.title).font(.headline).lineLimit(1)
                .help(session.title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button("Conversaciones guardadas", systemImage: "clock.arrow.circlepath") { listing = true }
                .help("Conversaciones guardadas")
                .popover(isPresented: $listing, arrowEdge: .bottom) {
                    ChatList(session: session) { listing = false }
                }
            Button("Ajustes del asistente", systemImage: "gearshape") { settings = true }
                .help("Ajustes del asistente")
            Button("Conversación nueva", systemImage: "square.and.pencil") { session.reset(); writing = true }
                .disabled(session.messages.isEmpty)
                .help("Conversación nueva")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var conversation: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(session.messages) { message in
                    MessageView(message: message, resolve: session.resolve)
                }
            }
            .padding(12)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .id(session.chatID)
    }

    private var start: some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(session.chats.prefix(3)) { ChatRow(chat: $0, session: session) {} }
                        if session.chats.count > 3 {
                            Button("Ver todo (\(session.chats.count))") { listing = true }
                                .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary).padding(8)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 16)
                    VStack(spacing: 8) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                            .accessibilityHidden(true)
                        Text("¿Qué quieres diseñar?").font(.title3.bold())
                        Text("Revisarás el resultado en el visor antes de aplicarlo.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 8)
                    Spacer(minLength: 16)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .frame(minHeight: area.size.height)
            }
        }
    }

    private var connectionNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch session.connection {
            case .checking:
                Text("Comprobando la conexión…")
            case .connecting where session.kind == .chatGPT:
                ChatGPTSignIn(provider: session.chatGPT)
            case .connecting where session.kind == .claude:
                ClaudeSignIn(provider: session.claude)
            case .connecting:
                Text("Conectando…")
            case .unavailable(let reason):
                Text(reason)
            default:
                Text(session.kind == .claudeKey
                     ? "Añade tu clave de API de Anthropic para usar Claude."
                     : "Conecta \(session.kind.rawValue) para empezar.")
            }
            if session.connection == .disconnected, [.chatGPT, .claude].contains(session.kind) {
                Button("Iniciar sesión…") {
                    Task { session.kind == .claude ? await session.claude.connect() : await session.chatGPT.connect() }
                }
                .buttonStyle(.borderedProminent)
            }
            if session.connection != .checking {
                HStack {
                    Button("Abrir ajustes…") { settings = true }
                    if session.kind != .apple {
                        Button("Usar Apple Intelligence") { session.kind = .apple }.disabled(session.generating)
                    }
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding([.horizontal, .top], 10)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !session.attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(session.attachments) { file in AttachmentChip(file: file) { session.detach(file.id) } }
                    }
                }
                .scrollIndicators(.never)
            }
            if session.refusesAttachments {
                Text("Apple Intelligence no lee archivos. Elige otro modelo o quita los adjuntos.").font(.caption).foregroundStyle(.red)
            }
            TextField("Describe la pieza o el cambio", text: $session.input, axis: .vertical)
                .lineLimit(2...10)
                .textFieldStyle(.plain)
                .focused($writing)
                .onKeyPress(keys: [.return], phases: .down, action: returnKey)
                .accessibilityHint("Intro envía. Mayúsculas e Intro añade una línea.")
            if session.input.count > Self.maxLength {
                Text("El mensaje supera el límite: \(session.input.count) de \(Self.maxLength) caracteres.")
                    .font(.caption).foregroundStyle(.red)
            }
            HStack(spacing: 10) {
                if session.attaching {
                    ProgressView().controlSize(.small).accessibilityLabel("Leyendo los archivos")
                } else {
                    Button("Adjuntar archivos", systemImage: "plus", action: chooseFiles)
                        .help("Adjuntar imágenes, PDF o archivos de texto. También puedes arrastrarlos o pegar una imagen.")
                }
                modelMenu
                if !session.model.efforts.isEmpty { effortMenu }
                Spacer(minLength: 0)
                if session.generating {
                    Button("Detener", systemImage: "stop.circle.fill") { session.stop() }
                        .help("Detener la respuesta")
                        .keyboardShortcut(".", modifiers: .command)
                } else {
                    Button("Enviar", systemImage: "arrow.up.circle.fill") { session.send() }
                        .help("Enviar")
                        .foregroundStyle(canSend ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .disabled(!canSend)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title2)
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(writing ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator))
        }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { writing = true }
        .padding(10)
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.message = "Elige imágenes, PDF o archivos de texto para el asistente"
        panel.prompt = "Adjuntar"
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { session.attach(panel.urls) }
        writing = true
    }

    /// Every model of the accounts that are ready. The others offer to connect.
    private var modelMenu: some View {
        Menu {
            ForEach(ChatProviderKind.allCases) { kind in
                Section(kind.rawValue) {
                    switch session.connection(of: kind) {
                    case .connected:
                        ForEach(session.models(of: kind)) { model in
                            Toggle(model.name, isOn: Binding(get: { kind == session.kind && model == session.model },
                                                             set: { _ in session.use(model, of: kind) }))
                        }
                    case .checking: Button("Usar \(kind.rawValue)") { session.kind = kind }
                    default: Button("Conectar…") { settings = true }
                    }
                }
            }
        } label: {
            Text(session.model.name == session.kind.rawValue ? session.model.name : "\(session.kind.rawValue) · \(session.model.name)")
                .lineLimit(1)
        }
        .chatMenu()
        .disabled(session.generating)
        .help("Modelo que responde")
        .accessibilityLabel("Modelo")
        .accessibilityValue("\(session.kind.rawValue), \(session.model.name)")
    }

    private var effortMenu: some View {
        Menu {
            Picker("Razonamiento", selection: $session.effort) {
                ForEach(session.model.efforts, id: \.self) { Text(Self.name(ofEffort: $0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(Self.name(ofEffort: session.effort), systemImage: "brain").labelStyle(.titleAndIcon)
        }
        .chatMenu()
        .fixedSize()
        .disabled(session.generating)
        .help("Cuánto razona antes de responder. Más nivel tarda y consume más.")
        .accessibilityLabel("Razonamiento")
        .accessibilityValue(Self.name(ofEffort: session.effort))
    }

    private static func name(ofEffort effort: String) -> String {
        ["none": "Ninguno", "minimal": "Mínimo", "low": "Bajo", "medium": "Medio", "high": "Alto", "xhigh": "Muy alto",
         "max": "Máximo"][effort] ?? effort.capitalized
    }

    private func returnKey(_ press: KeyPress) -> KeyPress.Result {
        let editor = NSApp.keyWindow?.firstResponder as? NSTextView
        // Return confirms the candidate while an input method is composing.
        if editor?.hasMarkedText() == true { return .ignored }
        if press.modifiers.contains(.shift) {
            editor?.insertNewlineIgnoringFieldEditor(nil)
        } else if canSend {
            session.send()
        }
        return .handled
    }
}

private extension View {
    func chatMenu() -> some View {
        menuStyle(.button).buttonStyle(.borderless).font(.callout).foregroundStyle(.secondary)
    }
}

private struct AttachmentChip: View {
    let file: ChatAttachment
    var onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            if file.kind == .image, let image = NSImage(data: file.data) {
                Image(nsImage: image).resizable().scaledToFill().frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                Image(systemName: file.kind == .image ? "photo" : "doc.text").frame(width: 24, height: 32)
            }
            Text(file.name).font(.caption).lineLimit(1).truncationMode(.middle).frame(maxWidth: 120, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            if let onRemove {
                Button("Quitar \(file.name)", systemImage: "xmark", action: onRemove)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).font(.caption).help("Quitar")
            }
        }
        .padding(4)
        .padding(.trailing, 4)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .help(file.name)
        .accessibilityElement(children: .contain)
    }
}

/// ⌘V with files or an image on the clipboard. The text field takes the shortcut first and only pastes text.
private struct ImagePaste: NSViewRepresentable {
    let active: Bool
    let onFiles: ([URL]) -> Void
    let onImage: (Data) -> Void

    final class Watcher: NSView {
        var paste: (() -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window, event.charactersIgnoringModifiers == "v",
                      event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                      self.paste?() == true else { return event }
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) {
        view.paste = {
            guard active else { return false }
            let board = NSPasteboard.general
            if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
                onFiles(files)
                return true
            }
            // Text copied from some apps brings a picture of itself.
            guard board.string(forType: .string) == nil, let image = board.data(forType: .png) ?? board.data(forType: .tiff) else { return false }
            onImage(image)
            return true
        }
    }
}

private struct ChatRow: View {
    let chat: ChatArchive.Entry
    let session: ChatSession
    let onOpen: () -> Void
    @State private var hovering = false
    @State private var deleting = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                session.open(chat.id)
                onOpen()
            } label: {
                HStack {
                    Text(chat.title).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(chat.date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                        .font(.callout).foregroundStyle(.secondary).fixedSize()
                }
                .contentShape(Rectangle())
            }
            .help(chat.title)
            if hovering {
                Button("Eliminar", systemImage: "trash") { deleting = true }
                    .labelStyle(.iconOnly).foregroundStyle(.secondary).help("Eliminar la conversación")
                    .accessibilityHidden(true) // The row has the same action.
            }
        }
        .buttonStyle(.plain)
        .padding(8)
        .background(hovering || chat.id == session.chatID ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovering = $0 }
        .contextMenu { Button("Eliminar…", role: .destructive) { deleting = true } }
        .accessibilityAction(named: "Eliminar") { deleting = true }
        .confirmationDialog("¿Eliminar «\(chat.title)»?", isPresented: $deleting) {
            Button("Eliminar", role: .destructive) { session.delete(chat.id) }
        } message: { Text("No se puede deshacer. La pieza no cambia.") }
    }
}

private struct ChatList: View {
    @ObservedObject var session: ChatSession
    let close: () -> Void
    @State private var search = ""

    private var found: [ChatArchive.Entry] {
        session.chats.filter { search.isEmpty || $0.title.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(spacing: 8) {
            TextField("Buscar conversaciones", text: $search).textFieldStyle(.roundedBorder)
            if found.isEmpty {
                Text(session.chats.isEmpty ? "Aún no hay conversaciones guardadas." : "Sin resultados.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(found) { ChatRow(chat: $0, session: session, onOpen: close) } }
                }
            }
        }
        .padding(10)
        .frame(width: 320, height: 340)
    }
}

/// What the user can do while ChatGPT waits for the browser.
struct ChatGPTSignIn: View {
    let provider: ChatGPTProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let code = provider.page?.code {
                Text("Escribe este código en la página de ChatGPT:")
                HStack {
                    Text(code).font(.title2.monospaced().bold()).textSelection(.enabled)
                    Button("Copiar") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                    }
                }
                Text("Si la página lo rechaza, activa el acceso con código en los ajustes de seguridad de ChatGPT.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(provider.page == nil ? "Preparando el inicio de sesión…" : "Termina de iniciar sesión en el navegador.")
            }
            HStack {
                if provider.page != nil {
                    Button("Reabrir") { provider.openPage() }.help("Abrir otra vez la página en el navegador")
                    if provider.page?.code == nil {
                        Button("Usar código") { Task { await provider.connect(withCode: true) } }
                            .help("Úsalo si el navegador no vuelve a Otriform")
                    }
                }
                Button("Cancelar") { provider.cancelConnect() }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ClaudeSignIn: View {
    let provider: ClaudeCodeProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Termina de iniciar sesión en la página de Claude.")
            HStack {
                Button("Reabrir") { Task { await provider.connect() } }.help("Empezar de nuevo con otra página del navegador")
                Button("Cancelar") { provider.cancelConnect() }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MessageView: View {
    let message: ChatSession.Message
    let resolve: (Bool) -> Void

    private var formatted: AttributedString {
        (try? AttributedString(markdown: message.text,
                               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(message.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let files = message.attachments {
                VStack(alignment: .trailing, spacing: 4) { ForEach(files) { AttachmentChip(file: $0) } }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if message.role == .user, !message.text.isEmpty {
                Text(message.text).textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.leading, 36)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityLabel("Tú: \(message.text)")
            } else if message.role == .assistant, !message.text.isEmpty {
                Text(formatted).textSelection(.enabled)
                    // The model writes this text, so its links must not open anything.
                    .environment(\.openURL, OpenURLAction { _ in .discarded })
            }
            if message.state == .streaming {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(message.text.isEmpty ? "Pensando…" : message.operations == 0 ? "Preparando la respuesta…"
                         : "Diseñando la pieza: operación \(message.operations)…")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            if message.state == .stopped {
                Label("Respuesta detenida", systemImage: "stop.circle").font(.caption).foregroundStyle(.secondary)
            }
            if let issue = message.issue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.red).textSelection(.enabled)
            }
            if let proposal = message.proposal { ProposalView(proposal: proposal, resolve: resolve) }
            if message.role == .assistant, message.state != .streaming {
                Text(message.author ?? "Asistente").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

private struct ProposalView: View {
    let proposal: ChatSession.Proposal
    let resolve: (Bool) -> Void

    private var status: (title: String, icon: String) {
        switch proposal.status {
        case .pending: ("Vista previa en el visor", "eye")
        case .applied: ("Cambios aplicados", "checkmark.circle")
        case .discarded: ("Propuesta cancelada", "xmark.circle")
        case .expired: ("Propuesta caducada. Vuelve a pedirla.", "clock")
        case .stale: ("Descartada porque la pieza cambió", "arrow.triangle.2.circlepath")
        }
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label(status.title, systemImage: status.icon).font(.callout.bold())
                ForEach(Array(proposal.changes.enumerated()), id: \.offset) { _, change in
                    Text(change).font(.caption).textSelection(.enabled)
                }
                if proposal.status == .pending {
                    HStack {
                        Button("Aplicar") { resolve(true) }.buttonStyle(.borderedProminent)
                        Button("Cancelar") { resolve(false) }
                        Spacer()
                        Text("Caduca en \(Text(proposal.expires, style: .timer))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }
}
