import AppKit
import SwiftUI

struct ChatSettings: View {
    @ObservedObject var session: ChatSession
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    status(.chatGPT)
                    actions(.chatGPT, provider: session.chatGPT) {
                        if session.connection(of: .chatGPT) == .connecting {
                            ChatGPTSignIn(provider: session.chatGPT)
                        } else {
                            Button("Iniciar sesión…") { Task { await session.chatGPT.connect() } }
                                .disabled(session.chatGPT.executable == nil)
                        }
                    }
                    program("Codex", session.chatGPT.executable) { await session.chatGPT.use(executable: $0) }
                } header: { Text("ChatGPT") } footer: {
                    note("Inicias sesión en el navegador mediante Codex. El uso depende de tu plan de ChatGPT.")
                }
                Section {
                    status(.claude)
                    actions(.claude, provider: session.claude) {
                        if session.connection(of: .claude) == .connecting {
                            ClaudeSignIn(provider: session.claude)
                        } else {
                            Button("Iniciar sesión…") { Task { await session.claude.connect() } }
                                .disabled(session.claude.executable == nil)
                        }
                    }
                    program("Claude Code", session.claude.executable) { await session.claude.use(executable: $0) }
                } header: { Text("Claude") } footer: {
                    note("Inicias sesión en la página de Claude mediante tu Claude Code, que guarda la cuenta. El uso cuenta en tu plan.")
                }
                Section {
                    status(.claudeKey)
                    if !isConnected(.claudeKey) {
                        SecureField("Clave de API", text: $key, prompt: Text("sk-ant-…")).onSubmit(connectClaude)
                    }
                    actions(.claudeKey, provider: session.claudeKey) {
                        Button("Conectar", action: connectClaude)
                            .disabled(trimmedKey.isEmpty || session.connection(of: .claudeKey) == .connecting)
                    }
                } header: { Text("Claude con clave de API") } footer: {
                    note("Alternativa con una clave personal de Anthropic, que factura por consumo aparte de tu plan. Otriform la guarda en el Llavero.")
                }
                Section {
                    status(.apple)
                    Button("Comprobar") { Task { await session.apple.check() } }
                } header: { Text("Apple Intelligence") } footer: {
                    note("Funciona en este Mac, sin conexión externa. Prepara una operación por mensaje: caja, cilindro o perforación pasante.")
                }
            }
            .formStyle(.grouped)
            .onAppear { ChatProviderKind.allCases.forEach(session.checkConnection) }
            Divider()
            HStack {
                Text("Otriform nunca pide la contraseña de tus cuentas.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Listo") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 500, height: 560)
    }

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func isConnected(_ kind: ChatProviderKind) -> Bool {
        if case .connected = session.connection(of: kind) { true } else { false }
    }

    private func status(_ kind: ChatProviderKind) -> some View {
        LabeledContent("Estado") {
            switch session.connection(of: kind) {
            case .checking: Text("Comprobando…")
            case .connecting: Text(kind == .claudeKey ? "Conectando…" : "Esperando al navegador…")
            case .disconnected: Label("Sin conectar", systemImage: "circle.dashed")
            case .connected(let account): Label(account, systemImage: "checkmark.circle.fill")
            case .unavailable(let reason):
                Label(reason, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func actions(_ kind: ChatProviderKind, provider: any ChatProvider,
                         @ViewBuilder connect: () -> some View) -> some View {
        HStack {
            if isConnected(kind) {
                Button("Desconectar", role: .destructive) { Task { await provider.disconnect() } }
            } else {
                connect()
            }
            if session.connection(of: kind) != .connecting {
                Button("Comprobar") { Task { await provider.check() } }
                    .disabled(session.connection(of: kind) == .checking)
            }
        }
    }

    private func connectClaude() {
        let value = trimmedKey
        guard !value.isEmpty else { return }
        key = ""
        Task { await session.claudeKey.connect(key: value) }
    }

    private func program(_ name: String, _ url: URL?, use: @escaping (URL) async -> Void) -> some View {
        LabeledContent(name) {
            HStack {
                Text(url?.path ?? "No encontrado").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    .help(url?.path ?? "")
                Button("Localizar…") {
                    let panel = NSOpenPanel()
                    panel.message = "Elige el ejecutable de \(name)"
                    panel.showsHiddenFiles = true
                    guard panel.runModal() == .OK, let chosen = panel.url else { return }
                    Task { await use(chosen) }
                }
            }
        }
    }
}
