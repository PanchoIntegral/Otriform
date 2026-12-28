import Foundation
import FoundationModels

@Generable
enum PartRequest {
    case box
    case cylinder
    case hole
    case unsupported
}

@Generable
struct PartProposal {
    var kind: PartRequest
    var widthMm: Double?
    var lengthMm: Double?
    var heightMm: Double?
    var diameterMm: Double?
    var xMm: Double?
    var yMm: Double?

    static func request(_ prompt: String) async throws -> PartProposal {
        let session = LanguageModelSession(instructions: """
                Interpreta una sola operación de CAD. Caja = box (ancho, largo, altura en ese orden),
                cilindro = cylinder (diámetro y altura), agujero pasante XY = hole (diámetro, X e Y absolutas).
                Convierte a mm. Si falta una medida deja su campo ausente. Nunca inventes dimensiones.
                Si se solicitan varias operaciones, ediciones u otra geometría usa unsupported.
                """)
        return try await session.respond(to: prompt, generating: PartProposal.self).content
    }

    func feature(body: UUID?) throws -> Feature {
        func required(_ mm: Double?, _ name: String, coordinate: Bool = false) throws -> Double {
            guard let mm, mm.isFinite, (coordinate ? -10000.0...10000.0 : 0.001...10000.0).contains(mm)
            else { throw CADFailure.message("Indica un valor válido para \(name) en milímetros.") }
            return mm
        }
        switch kind {
        case .box:
            return try Feature(operation: .box(required(widthMm,"el ancho"),required(lengthMm,"el largo"),
                                               required(heightMm,"la altura")))
        case .cylinder:
            return try Feature(operation: .cylinder(required(diameterMm,"el diámetro")/2,required(heightMm,"la altura")))
        case .hole:
            guard let body else { throw CADFailure.message("Selecciona un cuerpo antes de pedir una perforación.") }
            return try Feature(operation: .hole(body,.xy,required(xMm,"X",coordinate: true),
                                                required(yMm,"Y",coordinate: true),required(diameterMm,"el diámetro")))
        case .unsupported:
            throw CADFailure.message("Pide una sola caja, un cilindro o una perforación pasante en XY.")
        }
    }
}

@MainActor
final class AppleProvider: ChatProvider {
    private(set) var connection = ChatConnection.checking { didSet { if connection != oldValue { onConnectionChange?() } } }
    var onConnectionChange: (() -> Void)?
    let models = [ChatModel(id: "", name: "Apple Intelligence", efforts: [])]

    func check() async {
        connection = SystemLanguageModel.default.isAvailable ? .connected("En este Mac")
            : .unavailable("El modelo local no está disponible. Actívalo en Ajustes del Sistema → Apple Intelligence.")
    }

    // There is no account to close.
    func disconnect() async {}

    func respond(to request: ChatRequest, onText: @escaping @MainActor (String, Int) -> Void) async throws -> ChatResponse {
        await check()
        if case .unavailable(let reason) = connection { throw ChatFailure.other(reason) }
        // Messages since the last proposal complete the missing dimensions.
        let start = request.history.lastIndex {
            $0.role == .assistant && (try? ChatResponse.decode($0.text))?.operations.isEmpty == false
        }.map { $0 + 1 } ?? 0
        let earlier = request.history[start...].filter { $0.role == .user }.suffix(3).map(\.text)
        let proposal = try await PartProposal.request((earlier + [request.prompt]).joined(separator: "\n"))
        try Task.checkCancellation()
        let response = Self.response(to: proposal, body: request.body)
        onText(response.message, response.operations.count)
        return response
    }

    static func response(to proposal: PartProposal, body: UUID?) -> ChatResponse {
        do {
            let feature = try proposal.feature(body: body)
            let fields: [String: Any]
            switch feature.operation {
            case .box(let x, let y, let z):
                fields = ["type": "create_box", "widthMm": x, "lengthMm": y, "heightMm": z]
            case .cylinder(let r, let h): fields = ["type": "create_cylinder", "radiusMm": r, "heightMm": h]
            case .hole(let id, _, let x, let y, let d):
                fields = ["type": "through_hole", "target": id.uuidString, "xMm": x, "yMm": y, "diameterMm": d, "axis": "+Z"]
            default: throw ChatFailure.invalidResponse
            }
            let data = try JSONSerialization.data(withJSONObject: fields)
            return ChatResponse(message: "He preparado \(feature.title). Revisa el resultado en el visor.",
                                operations: [try JSONDecoder().decode(AgentOperation.self, from: data)])
        } catch { return ChatResponse(message: error.localizedDescription, operations: []) }
    }
}
