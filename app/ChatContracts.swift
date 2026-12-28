import Foundation

extension URL {
    /// Where the chat providers keep their accounts. They may tie a sign-in to the exact path,
    /// so a folder from when the app was called Foxium stays in use.
    static func accountFolder(_ name: String) -> URL {
        let old = applicationSupportDirectory.appending(path: "Foxium/" + name)
        return FileManager.default.fileExists(atPath: old.path) ? old : applicationSupportDirectory.appending(path: "Otriform/" + name)
    }
}

enum ChatProviderKind: String, CaseIterable, Identifiable {
    case chatGPT = "ChatGPT", claude = "Claude", claudeKey = "Claude (API)", apple = "Apple Intelligence"
    var id: Self { self }
    var isExternal: Bool { self != .apple }
}

/// Something the user can pick in the chat. An empty `id` leaves the choice to the provider.
struct ChatModel: Identifiable, Equatable {
    let id: String
    let name: String
    var efforts = ["low", "medium", "high", "xhigh", "max"]
}

/// One finished message as the model sees it. Assistant text is the JSON it answered with.
struct ChatTurn: Codable, Equatable {
    enum Role: String, Codable { case user, assistant }
    let role: Role
    let text: String
}

struct ChatRequest {
    /// Previous messages, oldest first, without the current one.
    var history: [ChatTurn]
    var prompt: String
    /// CAD state as JSON, from `Workspace.chatContext`.
    let context: String
    let body: UUID?
    /// The `id` of a `ChatModel` of the provider.
    var model = ""
    var effort = "medium"
    /// Of the whole conversation, oldest first. The texts name them by `label`.
    var images: [ChatAttachment] = []
}

struct ChatResponse: Codable, Equatable {
    let message: String
    let operations: [AgentOperation]
    /// Names the group of steps in the history.
    var title: String?
}

enum ChatConnection: Equatable {
    case checking
    case disconnected
    case connecting
    /// The text describes the account, never a credential.
    case connected(String)
    case unavailable(String)
}

enum ChatFailure: LocalizedError, Equatable {
    case notConnected, invalidCredentials, limitReached, overloaded, offline, refused, invalidResponse
    /// The model kept writing without end. The text says how.
    case runaway(String)
    case other(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: "Conecta el proveedor en los ajustes del asistente."
        case .invalidCredentials: "El proveedor rechazó las credenciales. Vuelve a conectar la cuenta."
        case .limitReached: "Alcanzaste el límite de uso del proveedor. Espera o revisa tu plan."
        case .overloaded: "El proveedor está saturado. Inténtalo de nuevo en unos minutos."
        case .offline: "No hay conexión con el proveedor. Comprueba la red."
        case .refused: "El proveedor no respondió a esta solicitud. Prueba a reformularla."
        case .invalidResponse: "La respuesta llegó incompleta o con un formato no válido. Inténtalo de nuevo."
        case .runaway(let how): "La respuesta no terminaba (\(how)) y Otriform la detuvo. Vuelve a pedirla o divide el diseño en partes."
        case .other(let text): text
        }
    }
}

@MainActor
protocol ChatProvider: AnyObject {
    var connection: ChatConnection { get }
    /// Never empty. The first one is used until the user picks another.
    var models: [ChatModel] { get }
    /// Called on every `connection` change.
    var onConnectionChange: (() -> Void)? { get set }
    /// Reads the real state of the account and updates `connection`.
    func check() async
    func disconnect() async
    /// `onText` receives the whole visible message so far, not a delta, and how many operations have started.
    /// Cancelling the surrounding task stops the generation and throws `CancellationError`.
    func respond(to request: ChatRequest, onText: @escaping @MainActor (String, Int) -> Void) async throws -> ChatResponse
}

/// What an answer was computed against. A mismatch makes its operations obsolete.
/// The selection is left out: it already went in the request, and looking around the part must not waste an answer.
struct ChatSnapshot: Equatable {
    let document: UUID
    let revision: Int
}

struct ChatPlan: Equatable {
    enum Status: Equatable { case applied, discarded, expired, stale }
    let id: UUID
    let revision: Int
    let expires: Date
}
