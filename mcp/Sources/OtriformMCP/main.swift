import Foundation
import MCP
import Network

let server = Server(name: "otriform", version: "0.1.0", instructions: """
    Otriform es un CAD paramétrico. Diseña con propose_design a partir de get_document_summary, cuyo campo state describe \
    operaciones, variables, configuraciones, pasos detenidos, cuerpos, caras, aristas y selección. El usuario aprueba cada propuesta en Otriform.

    \(OperationCatalog.guide)
    """)
await server.addTool(
    Tool(name: "echo", description: "Comprueba el transporte stdio de Otriform.",
         inputSchema: ["type": "object", "properties": ["message": ["type": "string"]],
                       "required": ["message"]])
) { arguments, _ in
    .text(arguments["message"]?.stringValue ?? "")
}


let uuid: Value = ["type": "string", "format": "uuid"]
let number: Value = ["type": "number"]
let string: Value = ["type": "string"]
func object(_ fields: [String: Value], required: [String]) -> Value {
    .object(["type": "object", "properties": .object(fields),
             "required": .array(required.map(Value.string)), "additionalProperties": false])
}
// Unlike the chat models, MCP clients may leave out a result they do not reuse.
let variants = OperationCatalog.variants.map { variant in
    var variant = variant
    variant["required"] = (variant["required"] as? [String])?.filter { $0 != "resultRef" }
    return variant
}
let operations: Value = [
    "type": "array", "minItems": 1, "maxItems": .int(OperationCatalog.maxOperations),
    "items": ["oneOf": try JSONDecoder().decode(Value.self, from: JSONSerialization.data(withJSONObject: variants))]
]
let document = ["documentId": uuid]
let body = ["documentId": uuid, "bodyId": uuid]
let proposal: [String: Value] = ["documentId": uuid, "baseRevision": ["type": "integer"], "requestId": string]
let plan = ["documentId": uuid, "planId": uuid]

func register(_ name: String, _ description: String, _ fields: [String: Value], optional: Bool = false) async {
    await server.addTool(Tool(name: name, description: description,
                              inputSchema: object(fields, required: optional ? [] : fields.keys.sorted()))) { arguments, _ in
        do {
            let data = try await callApp(name, arguments)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let error = json["error"] as? String {
                return CallTool.Result(content: [.text(error)], isError: true)
            }
            return .text(String(decoding: data, as: UTF8.self))
        } catch {
            return CallTool.Result(content: [.text("OTRIFORM_UNAVAILABLE: Pide al usuario que abra Otriform y use MCP → Autorizar documento actual. (\(error))")], isError: true)
        }
    }
}
await register("get_document_summary", "Resume el documento autorizado y proporciona su ID y revisión.", document, optional: true)
await register("list_features", "Lista operaciones y parámetros. Consulta state para fórmulas, configuraciones y referencias perdidas.", document)
await register("get_measurements", "Devuelve dimensiones y volumen calculados por OCCT.", body)
await register("validate_geometry", "Devuelve la validación del cuerpo calculada por el motor.", body)
await register("propose_design", "Previsualiza un lote de operaciones CAD en milímetros. Sigue la guía del servidor. Si falla, corrige la causa y envía el lote completo con otro requestId. La aprobación ocurre en Otriform.",
               proposal.merging(["operations": operations]) { _, new in new })
await register("analyze_printability", "Comprueba el cierre de la malla visual y la envolvente X, Y y Z en la orientación actual.",
               body.merging(["buildVolumeMm": ["type": "array", "items": number, "minItems": 3, "maxItems": 3]]) { _, new in new })
await register("get_plan_status", "Consulta el estado de la propuesta.", plan)
await register("discard_plan", "Descarta una propuesta pendiente.", plan)
await register("propose_export", "Solicita exportar un cuerpo. La ruta y su aprobación se eligen en Otriform.",
               proposal.merging(["bodyId": uuid, "format": ["enum": ["step", "stl"]]]) { _, new in new })

try await server.start(transport: StdioTransport())
try await server.waitUntilFinished()

enum IPCFailure: Error { case unpaired, IO }

func callApp(_ tool: String, _ arguments: [String: Value]) async throws -> Data {
    let env = ProcessInfo.processInfo.environment
    let file = URL.applicationSupportDirectory.appending(path: "Otriform/mcp.json")
    let saved = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) ?? [:]
    guard let path = env["OTRIFORM_SOCKET"] ?? saved["socket"],
          let token = env["OTRIFORM_TOKEN"] ?? saved["token"] else { throw IPCFailure.unpaired }
    var message = arguments
    message["token"] = .string(token)
    message["tool"] = .string(tool)
    let data = try JSONEncoder().encode(message)
    guard data.count < 262144 else { throw IPCFailure.IO }

    let connection = NWConnection(to: .unix(path: path), using: NWParameters(tls: nil, tcp: NWProtocolTCP.Options()))
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "com.otriform.mcp.call")
            let call = IPCExchange(connection: connection, continuation: continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: data + Data([10]), completion: .contentProcessed { error in
                        if let error { call.finish(.failure(error)) }
                        else { call.read() }
                    })
                case .failed(let error), .waiting(let error): call.finish(.failure(error))
                case .cancelled: call.finish(.failure(IPCFailure.IO))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 120) { [weak call] in call?.finish(.failure(IPCFailure.IO)) }
            connection.start(queue: queue)
        }
    } onCancel: { connection.cancel() }
}

final class IPCExchange: @unchecked Sendable {
    let connection: NWConnection
    var continuation: CheckedContinuation<Data, Error>?
    var reply = Data()

    init(connection: NWConnection, continuation: CheckedContinuation<Data, Error>) {
        self.connection = connection
        self.continuation = continuation
    }

    // Access is serialized by the queue passed to NWConnection.start.
    func finish(_ result: Result<Data, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        continuation.resume(with: result)
    }

    func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { bytes, _, complete, error in
            if let error { self.finish(.failure(error)); return }
            self.reply.append(bytes ?? Data())
            if self.reply.count > 4_194_304 { self.finish(.failure(IPCFailure.IO)); return }
            if let end = self.reply.firstIndex(of: 10) { self.finish(.success(Data(self.reply[..<end]))) }
            else if complete { self.finish(.failure(IPCFailure.IO)) }
            else { self.read() }
        }
    }
}
