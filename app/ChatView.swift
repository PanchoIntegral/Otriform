import AppKit
import SwiftUI

struct ChatView: View {
    @ObservedObject var session: ChatSession
    @State private var settings = false
    @FocusState private var writing: Bool

    static let maxLength = 4000
    private static let examples = [
        "Crea una placa de 80 × 50 × 10 mm con cuatro agujeros de 6 mm a 10 mm de los bordes.",
        "Crea un cilindro de 20 mm de diámetro y 30 mm de altura."
    ]

    private var connected: Bool {
        if case .connected = session.connection { true } else { false }
    }

    private var canSend: Bool {
        connected && !session.generating && session.input.count <= Self.maxLength
            && !session.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            conversation
            Divider()
            if !connected { connectionNotice }
            composer
        }
        .frame(minWidth: 300, idealWidth: 340, maxWidth: 420, maxHeight: .infinity)
        .onChange(of: session.kind, initial: true) { session.checkConnection(of: session.kind) }
        .sheet(isPresented: $settings) { ChatSettings(session: session) }
        .alert("¿Enviar datos a \(session.kind.rawValue)?", isPresented: $session.askingConsent) {
            Button("Enviar") { session.allowSending() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("""
                Otriform enviará a \(session.kind == .chatGPT ? "OpenAI" : "Anthropic") los mensajes de esta conversación \
                y los datos de la pieza: operaciones, dimensiones y selección. No envía el archivo del proyecto.
                """)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label("Otriform AI", systemImage: "sparkles").labelStyle(.titleAndIcon).font(.headline).fixedSize()
            Spacer(minLength: 4)
            Picker("Proveedor", selection: $session.kind) {
                ForEach(ChatProviderKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .disabled(session.generating)
            Button("Conversación nueva", systemImage: "square.and.pencil") { session.reset() }
                .disabled(session.messages.isEmpty)
                .help("Conversación nueva")
            Button("Ajustes del asistente", systemImage: "gearshape") { settings = true }
                .help("Ajustes del asistente")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(10)
    }

    private var conversation: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if session.messages.isEmpty { empty }
                ForEach(session.messages) { message in
                    MessageView(message: message, resolve: session.resolve)
                }
            }
            .padding(12)
        }
        .defaultScrollAnchor(session.messages.isEmpty ? .top : .bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Describe la pieza o el cambio que necesitas").font(.headline)
            Text("Revisarás el resultado en el visor antes de aplicarlo.").foregroundStyle(.secondary)
            ForEach(Self.examples, id: \.self) { example in
                Button {
                    session.input = example
                    writing = true
                } label: {
                    Text(example).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Copia el ejemplo en el editor")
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
        VStack(alignment: .trailing, spacing: 4) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Describe tu pieza", text: $session.input, axis: .vertical)
                    .lineLimit(1...8)
                    .textFieldStyle(.roundedBorder)
                    .focused($writing)
                    .onKeyPress(keys: [.return], phases: .down, action: returnKey)
                    .accessibilityHint("Intro envía. Mayúsculas e Intro añade una línea.")
                if session.generating {
                    Button("Detener", systemImage: "stop.circle.fill") { session.stop() }
                        .help("Detener la respuesta")
                        .keyboardShortcut(".", modifiers: .command)
                } else {
                    Button("Enviar", systemImage: "arrow.up.circle.fill") { session.send() }
                        .help("Enviar")
                        .disabled(!canSend)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .imageScale(.large)
            if session.input.count > Self.maxLength {
                Text("El mensaje supera el límite: \(session.input.count) de \(Self.maxLength) caracteres.")
                    .font(.caption).foregroundStyle(.red)
            }
        }
        .padding(10)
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
            Text(message.role == .user ? "Tú" : "Asistente").font(.caption.bold()).foregroundStyle(.secondary)
            if message.role == .user {
                Text(message.text).textSelection(.enabled)
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            } else if !message.text.isEmpty {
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
