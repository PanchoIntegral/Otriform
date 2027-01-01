import Foundation
import Network

struct AgentOperation: Codable, Equatable {
    let type: String
    let variables: String?
    let expression: String?
    let suppressed: Bool?
    let replacement: String?
    let plane: String?
    let profile: String?
    let pointsMm: [[Double]]?
    let tool: String?
    let resultRef: String?
    let target: String?
    let featureId: UUID?
    let widthMm: Double?
    let lengthMm: Double?
    let heightMm: Double?
    let radiusMm: Double?
    let diameterMm: Double?
    let faceNumber: UInt32?
    let edgeNumber: UInt32?
    let distanceMm: Double?
    let thicknessMm: Double?
    let allEdges: Bool?
    let endRadiusMm: Double?
    let distance2Mm: Double?
    let startMm: [Double]?
    let neutralFaceNumber: UInt32?
    let faceNumbers: [UInt32]?
    let angleDegrees: Double?
    let inward: Bool?
    let side: String?
    let reversed: Bool?
    let follow: Bool?
    let sectionIds: [String]?
    let offsetsMm: [Double]?
    let guideIds: [String]?
    let dxMm: Double?
    let dyMm: Double?
    let dzMm: Double?
    let degrees: Double?
    let copy: Bool?
    let xMm: Double?
    let yMm: Double?
    let axis: String?
    let parameter: String?
    let valueMm: Double?
    let radiusVMm: Double?
    let topRadiusMm: Double?
    let tubeRadiusMm: Double?
    let reverseMm: Double?
    let depthMm: Double?
    let offsetMm: Double?
    let gapMm: Double?
    let countersinkMm: Double?
    let pitchUMm: Double?
    let pitchVMm: Double?
    let columns: Int?
    let rows: Int?
    let count: Int?
    let arcsDegrees: [Double]?
    let holesMm: [[Double]]?
    let pivotMm: [Double]?
    let teeth: Int?
    let moduleMm: Double?
    let boreMm: Double?
    let outerMm: Double?
    let ballMm: Double?
    let part: String?
    let metric: Int?
    let legsMm: [Double]?
    let anglesDegrees: [Double]?
    let kFactor: Double?
    let materialName: String?
    let densityGcm3: Double?
    let youngGPa: Double?
    let finish: String?
    let name: String?
    let component: String?
}

struct AgentRequest: Codable {
    let token: String
    let tool: String
    let documentId: UUID?
    let bodyId: UUID?
    let baseRevision: Int?
    let requestId: String?
    let planId: UUID?
    let operations: [AgentOperation]?
    let format: String?
    let buildVolumeMm: [Double]?
}

struct AgentReply: Codable {
    var error: String?
    var documentId: UUID?
    var revision: Int?
    var units: String?
    var bodyIds: [UUID]?
    var features: [AgentFeature]?
    var selectedBodyId: UUID?
    var faceNumber: UInt32?
    var edgeNumber: UInt32?
    var measurements: [AgentMeasurement]?
    var warnings: [String]?
    var meshClosed: Bool?
    var fitsBuildVolume: Bool?
    var planId: UUID?
    var status: String?
    var state: String?
}

struct AgentFeature: Codable {
    let id: UUID
    let title: String
    let name: String?
    let parameters: [String: Double]
}

struct AgentMeasurement: Codable {
    let bodyId: UUID
    let dimensionsMm: [Double]
    let volumeMm3: Double
    let valid: Bool

    init(_ body: Body) {
        bodyId = body.id
        dimensionsMm = [body.dimensions.x, body.dimensions.y, body.dimensions.z]
        volumeMm3 = body.volume
        valid = true
    }

    enum CodingKeys: String, CodingKey { case bodyId, dimensionsMm, volumeMm3, valid }
}

extension DetailKind {
    var parameterName: String {
        switch self {
        case .fillet: "radius"
        case .chamfer: "distance"
        case .shell: "thickness"
        case .variableFillet: "radius"
        case .asymmetricChamfer: "distance"
        case .draft: "angle"
        case .rib: "thickness"
        }
    }

    var secondParameterName: String? {
        switch self {
        case .variableFillet: "endRadius"
        case .asymmetricChamfer: "distance2"
        case .rib: "height"
        case .fillet, .chamfer, .shell, .draft: nil
        }
    }
}

extension Feature {
    var agentView: AgentFeature {
        let parameters: [String: Double]
        switch operation {
        case .box(let x, let y, let z): parameters = ["width": x, "length": y, "height": z]
        case .cylinder(let r, let h): parameters = ["radius": r, "height": h]
        case .hole(_, _, let u, let v, let d): parameters = ["x": u, "y": v, "diameter": d]
        case .sketch(_, let circle, let u, let v, let w, let l):
            parameters = circle ? ["u": u, "v": v, "radius": w] : ["u": u, "v": v, "width": w, "length": l]
        case .ellipse(_, let u, let v, let a, let b):
            parameters = ["u": u, "v": v, "radiusU": a, "radiusV": b]
        case .polygon(let profile):
            parameters = ["vertices": Double(profile.vertices.count)]
        case .drill(_, let d): parameters = ["diameter": d.diameter, "columns": Double(d.columns), "rows": Double(d.rows)]
        case .mirror(_, _, let offset): parameters = ["offset": offset]
        case .relief(_, let depth, _): parameters = ["depth": depth]
        case .revolve(_, let angle): parameters = ["degrees": angle]
        case .press(_,let face,let distance,_): parameters = ["faceNumber": Double(face),"distance": distance]
        case .bend(let b):
            var values = ["legA":b.a, "legB":b.b, "width":b.width, "thickness":b.thickness, "radius":b.radius, "k":b.k, "degrees":b.degrees]
            if b.down == true { values["down"] = 1 }
            if let c = b.second {
                values.merge(["legC":c.length, "radius2":c.radius, "k2":c.k, "degrees2":c.degrees, "down2":c.down ? 1 : 0]) { $1 }
            }
            parameters = values
        case .bearing(let b): parameters = ["bore": b.bore, "outer": b.outer, "width": b.width, "ball": b.ball, "count": Double(b.count)]
        case .transmission(_,_,let angle): parameters = ["angle": angle]
        case .gear(let g): parameters = ["teeth": Double(g.teeth), "module": g.module, "thickness": g.thickness, "bore": g.bore]
        case .joint(_,_,let j): parameters = ["position": j.position, "lower": j.lower, "upper": j.upper, "axis": Double(j.axis.index)]
        case .hardware(let part, let size, let length):
            parameters = ["diameter": Double(size.rawValue), "length": part.variableLength ? length :
                          (part == .nut ? size.dimensions.nut : size.dimensions.thickness)]
        case .loft(_, _, let h): parameters = ["height": h]
        case .sweep(_, let r): parameters = ["radius": r]
        case .profileSweep, .guidedLoft: parameters = Dictionary(uniqueKeysWithValues: operation.sections.enumerated().map { ("offset\($0.offset + 1)", $0.element.offset) })
        case .mate(_, _, _, let gap): parameters = ["gap": gap]
        case .twoSided(_, let h, let r): parameters = ["height": h, "reverse": r]
        case .extrude(_, let h): parameters = ["height": h]
        case .featurePattern(_, let pattern):
            var values = ["count": Double(pattern.total)]
            switch pattern.kind {
            case .linear: values["distance"] = pattern.spacing
            case .circular: values["angle"] = pattern.angle
            case .mirror: values["offset"] = pattern.offset
            case .curve: break
            }
            parameters = values
        case .detail(_, let detail, let size):
            var values = [detail.kind.parameterName: size]
            if let name = detail.kind.secondParameterName, let second = detail.second { values[name] = second }
            if detail.face > 0 { values[detail.kind == .draft ? "neutralFaceNumber" : "faceNumber"] = Double(detail.face) }
            for (i, wall) in (detail.walls ?? []).enumerated() { values["wall\(i + 1)"] = Double(wall.face) }
            if detail.kind == .draft { values["inward"] = detail.outward == true ? 0 : 1 }
            if detail.kind == .rib { (values["side"], values["reversed"]) = (Double(detail.side ?? 0), detail.reversed == true ? 1 : 0) }
            if detail.edge > 0 { values["edgeNumber"] = Double(detail.edge) }
            if detail.face == 0 && detail.edge == 0 { values["allEdges"] = 1 }
            parameters = values
        case .transform(_, let motion):
            parameters = ["dx": motion.x, "dy": motion.y, "dz": motion.z, "degrees" + motion.axis.rawValue: motion.degrees]
        case .pattern(_, _, let r):
            parameters = ["count": Double(r.count), "dx": r.step.x, "dy": r.step.y, "dz": r.step.z,
                          "degrees" + r.step.axis.rawValue: r.step.degrees]
        case .path3D, .cut, .fuse, .common, .imported: parameters = [:]
        }
        return AgentFeature(id: id, title: kind, name: name, parameters: parameters)
    }
}

@MainActor
final class AgentSession {
    struct Plan {
        let id: UUID
        let requestId: String
        let revision: Int
        let operations: [AgentOperation]
        let tool: String
        let bodyId: UUID?
        let format: String?
        let expires: Date
        var status: String
    }

    let token = UUID().uuidString + UUID().uuidString
    let document: UUID
    let folder: URL
    // The MCP helper reads this file on every call, so clients register once.
    static let connectionFile = URL.applicationSupportDirectory.appending(path: "Otriform/mcp.json")
    var path: String { folder.appendingPathComponent("cad.sock").path }
    private let listener: NWListener
    var calls = 0
    let expires: Date
    var plans: [UUID: Plan] = [:]

    init(document: UUID, expires: Date, handler: @escaping @MainActor (AgentRequest) async -> AgentReply) throws {
        self.document = document
        self.expires = expires
        folder = URL(fileURLWithPath: "/tmp/otriform-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        parameters.requiredLocalEndpoint = .unix(path: folder.appendingPathComponent("cad.sock").path)
        do {
            listener = try NWListener(using: parameters)
            try FileManager.default.createDirectory(at: Self.connectionFile.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let connection = try JSONEncoder().encode(["socket": folder.appendingPathComponent("cad.sock").path,
                                                       "token": token])
            try? FileManager.default.removeItem(at: Self.connectionFile)
            guard FileManager.default.createFile(atPath: Self.connectionFile.path, contents: connection,
                                                 attributes: [.posixPermissions: 0o600]) else {
                throw CADFailure.message("No se pudo guardar la conexión MCP.")
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        let queue = DispatchQueue(label: "com.otriform.ipc")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 125) { connection.cancel() }
            Self.receive(connection, data: Data(), handler: handler)
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
        // Another Otriform instance may have authorized a newer session.
        if let data = try? Data(contentsOf: Self.connectionFile),
           (try? JSONDecoder().decode([String: String].self, from: data))?["token"] == token {
            try? FileManager.default.removeItem(at: Self.connectionFile)
        }
        try? FileManager.default.removeItem(at: folder)
    }

    private nonisolated static func receive(
        _ connection: NWConnection, data: Data,
        handler: @escaping @MainActor (AgentRequest) async -> AgentReply
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262144) { chunk, _, complete, error in
            let bytes = data + (chunk ?? Data())
            guard error == nil, bytes.count <= 262144 else { connection.cancel(); return }
            guard let newline = bytes.firstIndex(of: 10) else {
                if complete { connection.cancel() } else { receive(connection, data: bytes, handler: handler) }
                return
            }
            guard let request = try? JSONDecoder().decode(AgentRequest.self, from: bytes[..<newline]) else {
                connection.cancel()
                return
            }
            Task {
                let reply = await handler(request)
                let data = (try? JSONEncoder().encode(reply)) ?? Data()
                connection.send(content: data + Data([10]), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}
