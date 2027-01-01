import Foundation
import OtriformEngine
import simd

enum CADFailure: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

enum Plane: Int32, Codable, CaseIterable, Identifiable {
    case xy, xz, yz
    var id: Self { self }
    var title: String { ["XY", "XZ", "YZ"][Int(rawValue)] }
}

enum RotationAxis: String, Codable, CaseIterable {
    case x = "X", y = "Y", z = "Z"
    var index: Int32 { self == .x ? 0 : self == .y ? 1 : 2 }
}

struct Placement: Codable, Equatable {
    var x = 0.0, y = 0.0, z = 0.0
    var axis = RotationAxis.z
    var degrees = 0.0
    var copy = false
    /// Turns around this point instead of the center of the body.
    var pivot: SIMD3<Double>?

    /// The same motion written as a turn around `center` and a shift, which is what the engine takes.
    func resolved(about center: SIMD3<Double>) -> Placement {
        guard let pivot else { return self }
        var direction = SIMD3<Double>.zero
        direction[Int(axis.index)] = 1
        let arm = center - pivot
        let shift = simd_quatd(angle: degrees.remainder(dividingBy: 360) * .pi / 180, axis: direction).act(arm) - arm
        return Placement(x: x + shift.x, y: y + shift.y, z: z + shift.z, axis: axis, degrees: degrees, copy: copy)
    }
}

/// Repeats a tool body and joins it to a base or cuts it from it.
struct Repetition: Codable, Equatable {
    /// Total, including the tool where it already is.
    var count = 4
    var step = Placement()
    var subtract = false

    func placement(_ i: Int) -> Placement {
        let n = Double(i)
        return Placement(x: n*step.x, y: n*step.y, z: n*step.z, axis: step.axis, degrees: n*step.degrees, pivot: step.pivot)
    }
}

enum Finish: String, Codable, CaseIterable {
    case steel = "Acero", copper = "Cobre", graphite = "Grafito", jade = "Jade", blue = "Azul"
    var color: SIMD3<Float> {
        switch self {
        case .steel: SIMD3(0.67, 0.78, 0.88)
        case .copper: SIMD3(0.96, 0.56, 0.32)
        case .graphite: SIMD3(0.38, 0.42, 0.50)
        case .jade: SIMD3(0.26, 0.81, 0.64)
        case .blue: SIMD3(0.26, 0.56, 0.98)
        }
    }
}

// Physical properties only. Finish stays purely visual.
struct PhysicalMaterial: Codable, Equatable {
    var name: String
    var density: Double // g/cm³
    var youngModulus: Double? // GPa

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CADFailure.message("Escribe el nombre del material.")
        }
        guard density.isFinite, density > 0 else {
            throw CADFailure.message("La densidad del material debe ser un número positivo en g/cm³.")
        }
        if let youngModulus, !youngModulus.isFinite || youngModulus <= 0 {
            throw CADFailure.message("El módulo de Young debe ser un número positivo en GPa.")
        }
    }
}

/// An end or a face of the edge of a detail with two measures.
struct DetailSide: Equatable {
    let number: UInt32
    let at: SIMD3<Double>
}

/// A word written over a point of the model.
struct ViewportMark: Equatable {
    let text: String
    let at: SIMD3<Float>
    /// Draws an arrow from here to `at`.
    var from: SIMD3<Float>? = nil
}

enum DetailKind: String, Codable {
    case fillet, chamfer, shell, variableFillet, asymmetricChamfer, draft, rib

    /// What the second measure is told apart by: the ends of the edge or the faces beside it. Nil with one measure.
    var anchoring: Anchoring? {
        switch self {
        case .variableFillet: .ends
        case .asymmetricChamfer: .faces
        case .fillet, .chamfer, .shell, .draft, .rib: nil
        }
    }

    var secondDimension: String { self == .variableFillet ? "Radio final" : "Distancia B" }

    var title: String {
        switch self {
        case .fillet: "Redondeo"
        case .chamfer: "Chaflán"
        case .shell: "Vaciado"
        case .variableFillet: "Redondeo variable"
        case .asymmetricChamfer: "Chaflán asimétrico"
        case .draft: "Desmoldeo"
        case .rib: "Nervadura"
        }
    }

    var dimension: String {
        switch self {
        case .fillet: "Radio"
        case .chamfer: "Distancia"
        case .shell: "Espesor"
        case .variableFillet: "Radio inicial"
        case .asymmetricChamfer: "Distancia A"
        case .draft: "Ángulo"
        case .rib: "Espesor"
        }
    }
}

/// A side face of a draft angle, by number for the current revision and by reference across them.
struct Wall: Codable, Equatable {
    var face: UInt32
    var reference: FaceReference?
}

struct Detail: Codable, Equatable {
    let kind: DetailKind
    var face: UInt32
    var edge: UInt32
    var faceReference: FaceReference?
    var edgeReference: EdgeReference?
    /// The final radius or distance B, only with two measures.
    var second: Double?
    var anchor: EdgeAnchor?
    /// The starting vertex or face A, one-based and only for the current revision. `anchor` decides over it.
    var anchorNumber: UInt32?
    /// The starting point as a proposal gives it. It is not kept once there is an anchor.
    var startMm: [Double]?
    /// Only a draft angle has them. Its neutral face is `face`.
    var walls: [Wall]?
    var outward: Bool?
    /// Only a rib has them: the open path drawn in the frame of `face`, the side of its thickness (1 left, -1 right,
    /// nil centred) and whether it grows into the face. Without `second`, its height, it grows until it meets the body.
    var path: UUID?
    var side: Int?
    var reversed: Bool?

    mutating func toggle(wall number: UInt32) {
        var list = walls ?? []
        if let index = list.firstIndex(where: { $0.face == number }) { list.remove(at: index) }
        else if number != face { list.append(Wall(face: number)) }
        walls = list.sorted { $0.face < $1.face }
    }

    var scope: String {
        if kind == .rib { return "Apoyo en cara \(face) · " + (second == nil ? "hasta el primer contacto" : "altura fija") }
        if kind == .draft { return "Cara neutra \(face) · \(walls?.count ?? 0) paredes" }
        if kind == .shell { return "Abertura en cara \(face)" }
        if edge != 0 { return "Arista \(edge)" }
        if face != 0 { return "Contorno de cara \(face)" }
        return "Todas las aristas"
    }
}

enum Operation: Codable, Equatable {
    case box(Double, Double, Double)
    case cylinder(Double, Double)
    case sketch(Plane, Bool, Double, Double, Double, Double)
    case ellipse(Plane, Double, Double, Double, Double)
    case polygon(PolygonSketch)
    case extrude(UUID, Double)
    case twoSided(UUID, Double, Double)
    case relief(UUID, Double, Bool)
    case press(UUID, UInt32, Double, FaceReference? = nil)
    /// Repeats what the step `seed` did, on the body it left.
    case featurePattern(seed: UUID, distribution: Distribution)
    case loft(UUID, UUID, Double)
    case sweep(UUID, Double)
    /// A closed section carried along an open path.
    case profileSweep(section: SectionUse, path: UUID)
    /// A solid through sections in order; the guides are contained in its surface.
    case guidedLoft(sections: [SectionUse], guides: [UUID])
    /// A path in space for a sweep to follow. It has no body of its own.
    case path3D(Path3D)
    case bend(SheetBend)
    case gear(SpurGear)
    case bearing(Bearing)
    case transmission(UUID, UUID, Double)
    case joint(UUID, UUID, Joint)
    case hardware(Fastener, Metric, Double)
    case mate(UUID, UUID, RotationAxis, Double)
    case revolve(UUID, Double)
    case mirror(UUID, Plane, Double)
    case drill(UUID, Drilling)
    case hole(UUID, Plane, Double, Double, Double)
    case transform(UUID, Placement)
    case detail(UUID, Detail, Double)
    case pattern(UUID, UUID, Repetition)
    case fuse(UUID, UUID)
    case common(UUID, UUID)
    case cut(UUID, UUID)
    case imported(Data)
}

/// The steps that arrived together in one proposal.
struct Batch: Codable, Hashable {
    var id = UUID()
    let title: String
}

extension PolygonSketch {
    static let maxConstraints = 512

    /// What a document may say in its constraints, whoever wrote it. Whether they can be met is the solver's business.
    func checkConstraints() throws {
        guard let constraints, !constraints.isEmpty else { return }
        guard constraints.count <= Self.maxConstraints else {
            throw CADFailure.message("Máximo \(Self.maxConstraints) restricciones por boceto.")
        }
        let corners = vertices.compactMap(\.id), holes = openingIDs ?? []
        let circles = Set(holes), points = circles.union(corners)
        guard points.count == corners.count + holes.count else { throw CADFailure.message("El boceto repite identificadores.") }
        let curves = Set(vertices.indices.filter(hasSide).compactMap { vertices[$0].id })
        let sides = curves.subtracting(vertices.filter { $0.spline != nil }.compactMap(\.id))
        let arcs = Set(vertices.filter { ($0.arcDegrees ?? 0) != 0 }.compactMap(\.id)).intersection(sides)
        let round = circles.union(arcs)
        var names = Set<UUID>()
        for constraint in constraints {
            guard names.insert(constraint.id).inserted else { throw CADFailure.message("Restricción repetida.") }
            let refs = constraint.refs
            func takes(_ roles: Set<UUID>...) -> Bool { refs.count == roles.count && zip(refs, roles).allSatisfy { $1.contains($0) } }
            let found: Bool
            var range: ClosedRange<Double>?
            switch constraint.kind {
            case .coincident, .horizontal, .vertical: found = takes(points, points)
            case .distance: (found, range) = (takes(points, points), 0.001...30000)
            case .parallel, .perpendicular: found = takes(sides, sides)
            case .angle: (found, range) = (takes(sides, sides), -180...180)
            case .tangent: found = takes(sides, sides.union(circles))
            case .equal: found = takes(sides, sides) || takes(circles, circles)
            case .concentric: found = takes(round, round)
            case .symmetric: found = takes(points, points, sides)
            case .radius: (found, range) = (takes(round), 0.001...10000)
            case .diameter: (found, range) = (takes(round), 0.002...20000)
            case .fixed: found = takes(points)
            case .rigid: found = takes(sides)
            case .smooth, .curvature: found = takes(curves, curves) // The solver checks that they are consecutive.
            }
            // The axis of a symmetry may start at one of its points.
            let continuity = constraint.kind == .smooth || constraint.kind == .curvature
            let distinct = constraint.kind == .symmetric ? Array(refs.prefix(2)) : continuity ? [] : refs
            guard found, Set(distinct).count == distinct.count else {
                throw CADFailure.message("La restricción «\(constraint.kind.rawValue)» usa referencias que no existen o no le sirven.")
            }
            if let range {
                guard let value = constraint.value, range.contains(value) else {
                    throw CADFailure.message("Cota «\(constraint.kind.rawValue)» ausente o fuera de rango.")
                }
            } else if constraint.value != nil {
                throw CADFailure.message("La restricción «\(constraint.kind.rawValue)» no admite cota.")
            }
        }
    }

    /// For a profile written again from scratch, after `keepIDs`: the constraints and side rules stay, or the new profile is refused.
    mutating func keepConstraints(of old: PolygonSketch) throws {
        let ruled = old.ruledVertices
        guard !ruled.isEmpty || old.constraints?.isEmpty == false else { return }
        let lost = CADFailure.message("El perfil nuevo pierde puntos con reglas o restricciones. Consérvalos, o pide al usuario que las quite.")
        func kept(_ i: Int) throws -> Int {
            guard let j = vertices.firstIndex(where: { $0.id == old.vertices[i].id }) else { throw lost }
            return j
        }
        for i in ruled {
            let was = old.vertices[i], j = try kept(i)
            vertices[j].rule = was.rule
            vertices[j].lockedLength = was.lockedLength
            vertices[j].fixed = was.fixed
            vertices[j].reference = try was.reference.map(kept)
            // These two hold whatever geometry they are given, so the solver alone would accept a change.
            if was.fixed == true, length(vertices[j].position - was.position) > 0.01 { throw lost }
            if was.rule == .rigid, length(vector(j) - old.vector(i)) > 0.01 { throw lost }
        }
        constraints = old.constraints
        var solved = self
        do {
            try checkConstraints()
            try solved.solveRelations()
        } catch {
            throw CADFailure.message("El perfil nuevo no puede conservar las restricciones del boceto: \(error.localizedDescription) Mantén los puntos, arcos y huecos que usan, o pide al usuario que las quite.")
        }
        // The assistant reads coordinates with three decimals, so a small correction is not a contradiction.
        guard zip(vertices, solved.vertices).allSatisfy({ length($0.position - $1.position) <= 0.01 }),
              zip(openings, solved.openings).allSatisfy({ length($0 - $1) <= 0.01 }) else {
            throw CADFailure.message("Las medidas nuevas contradicen las restricciones del boceto. Cambia la variable de la cota o pide al usuario que la quite.")
        }
        self = solved
    }
}

extension PolygonSketch {
    /// For a profile written again from scratch, after `keepIDs` and the constraints: every spline stays as it was, or it is refused.
    func checkKeptSplines(of old: PolygonSketch) throws {
        for j in old.vertices.indices {
            guard let spline = old.vertices[j].spline else { continue }
            guard let i = vertices.firstIndex(where: { $0.id == old.vertices[j].id }), let kept = vertices[i].spline,
                  kept.interpolated == spline.interpolated, kept.points.count == spline.points.count,
                  zip(kept.points, spline.points).allSatisfy({ length($0 - $1) <= 0.01 }),
                  length(vertices[i].position - old.vertices[j].position) <= 0.01,
                  length(vertices[next(i)].position - old.vertices[old.next(j)].position) <= 0.01 else {
                throw CADFailure.message("El perfil nuevo perdería o cambiaría una spline. Envía los dos extremos de cada lado con spline sin moverlos y sin arco, o pide al usuario que lo edite.")
            }
        }
    }

    var ruledVertices: [Int] {
        vertices.indices.filter { vertices[$0].rule != .free || vertices[$0].lockedLength != nil || vertices[$0].fixed == true }
    }

    /// What a rewrite with only points and circles cannot express.
    var hasContoursOrConstruction: Bool {
        vertices.contains { $0.contour != nil || $0.construction == true } || constructionOpenings?.isEmpty == false
    }

    func keepsContours(of old: PolygonSketch) -> Bool {
        guard old.hasContoursOrConstruction else { return true }
        return vertices.map(\.contour) == old.vertices.map(\.contour) && vertices.map(\.construction) == old.vertices.map(\.construction)
            && Set(old.constructionOpenings ?? []).isSubset(of: constructionOpenings ?? [])
    }

    /// Nil when the profile is one main contour with circles inside, built as always so that names and volumes do not change.
    /// Otherwise the nesting. Throws what is wrong with a closed outline.
    func nesting() throws -> [Int]? {
        var error = FXError()
        let outline = points, holes = bores, main = loops.map(\.id) == [mainID]
        // Only the region functions take splines.
        if loops.contains(where: { !$0.splines.isEmpty }) { return try regionParents() }
        if main, fx_validate_polygon(plane.rawValue, outline, outline.count, holes, holes.count, &error) != 0 { return nil }
        if !main { return try regionParents() }
        if let parents = try? regionParents(), parents.dropFirst().contains(where: { $0 != 0 }) { return parents }
        throw Kernel.failure(&error)
    }

    /// The region an operation builds, or nil when the single-contour functions do it.
    func solid(_ chosen: [UUID]?) throws -> SketchRegion? {
        let gone = StepStop(cause: .lost, message: "La región elegida ya no existe en el perfil. Elige otra.")
        guard let parents = try nesting() else {
            guard chosen == nil || chosen == [mainID] else { throw gone }
            return nil
        }
        let ids = try regionIDs(parents: parents)
        if let chosen {
            guard chosen.count == 1 else {
                throw StepStop(cause: .ambiguous, message: "Cada operación genera una sola región. Elige una y crea otra operación para las demás.")
            }
            guard ids.contains(chosen[0]) else { throw gone }
            return try region(chosen[0], parents: parents)
        }
        guard ids.count == 1 else {
            throw StepStop(cause: .ambiguous, message: "El perfil tiene \(ids.count) regiones. Elige cuál usa este paso.")
        }
        return try region(ids[0], parents: parents)
    }
}

private extension SketchRegion {
    func withLoops<T>(_ body: ([FXLoop], Int) -> T) -> T {
        PolygonSketch.withEngineLoops(loops, splines) { body($0, $0.count) }
    }
}

struct Feature: Codable, Identifiable {
    var id = UUID()
    var operation: Operation
    var finish: Finish?
    var material: PhysicalMaterial?
    /// What the step stands for in the design, such as «Ala».
    var name: String?
    var batch: Batch?
    /// Path in the component tree, such as «Dron/Motores». Without one, a body belongs where its base did.
    var component: String?
    /// Only explicit suppression is saved. Older documents omit the field.
    var suppressed: Bool?
    var formulas: [String: String]?
    /// The region of the profile this operation builds. Nil while the profile has only one.
    var regions: [UUID]?
    var title: String { name ?? kind }
    var kind: String {
        switch operation {
        case .box: "Caja"
        case .cylinder: "Cilindro"
        case .sketch(_, let circle, _, _, _, _): circle ? "Círculo" : "Rectángulo"
        case .ellipse: "Elipse"
        case .polygon(let profile): profile.isPath ? "Trayectoria" : (profile.support == nil ? "Perfil libre" : "Boceto en cara")
        case .relief(_, _, let cut): cut ? "Corte extruido" : "Relieve"
        case .press: "Extruir cara"
        case .featurePattern(_, let pattern): "Patrón " + pattern.kind.title.lowercased() + " · \(pattern.total)"
        case .loft: "Transición"
        case .sweep: "Barrido"
        case .profileSweep: "Barrido libre"
        case .guidedLoft(let sections, let guides): "Transición guiada · \(sections.count) secciones" + (guides.isEmpty ? "" : ", \(guides.count) guías")
        case .path3D: "Trayectoria 3D"
        case .bend(let bend): "Chapa plegada " + bend.folds.map { $0.degrees.formatted() + "°" }.joined(separator:" y ")
        case .bearing: "Rodamiento de bolas"
        case .transmission: "Transmisión"
        case .gear(let gear): "Engranaje · \(gear.teeth) dientes"
        case .joint(_,_,let joint): "Articulación · " + joint.kind.rawValue
        case .hardware(let part, let size, _): "\(part.rawValue) M\(size.rawValue)"
        case .mate: "Ensamblar"
        case .revolve: "Revolución"
        case .mirror: "Simetría"
        case .drill: "Patrón de agujeros"
        case .extrude, .twoSided: "Extrusión"
        case .hole: "Perforación"
        case .detail(_, let detail, _): detail.kind.title
        case .transform(_, let motion): motion.copy ? "Duplicar" : "Transformar"
        case .pattern(_, _, let r): "Patrón de \(r.subtract ? "cortes" : "cuerpos") · \(r.count)"
        case .fuse: "Unión"
        case .common: "Intersección"
        case .cut: "Resta"
        case .imported: "STEP importado"
        }
    }
}

struct Project: Codable {
    static let currentVersion = 21 // Older builds cannot read a detail with two measures.
    var schemaVersion = Self.currentVersion
    var documentId = UUID()
    var units = "mm"
    var features: [Feature] = []
    var variables: String?
    var configurations: PartConfigurations?

    /// Where each feature belongs, in one pass: a base always comes before what is built on it.
    var components: [UUID: String] {
        features.reduce(into: [:]) { paths, feature in
            paths[feature.id] = feature.component ?? feature.operation.base.flatMap { paths[$0] }
        }
    }

    /// The body each feature repeats, or itself. Copies of a copy share the first original, also after being moved or assembled.
    var originals: [UUID: UUID] {
        features.reduce(into: [:]) { originals, feature in
            originals[feature.id] = feature.operation.repeated.flatMap { originals[$0] } ?? feature.id
        }
    }
}

private extension Project {
    /// Without what changes no shape: names, finishes and materials, which are always worked out again.
    var undressed: Project {
        var result = self
        for i in features.indices { (result.features[i].name, result.features[i].finish, result.features[i].material) = (nil, nil, nil) }
        return result
    }
}

extension Operation {
    /// The body whose finish, material and component carry over to the result.
    var base: UUID? {
        switch self {
        case .polygon(let profile): profile.support?.body
        case .transmission(_, let id, _), .joint(_, let id, _), .press(let id, _, _, _), .mate(_, let id, _, _), .drill(let id, _),
             .mirror(let id, _, _), .relief(let id, _, _), .detail(let id, _, _), .transform(let id, _), .hole(let id, _, _, _, _),
             .cut(let id, _), .pattern(let id, _, _), .fuse(let id, _), .common(let id, _), .featurePattern(let id, _): id
        default: nil
        }
    }

    /// The body this operation repeats while leaving it in place.
    var copied: UUID? {
        switch self {
        case .transform(let id, let motion) where motion.copy: id
        case .mirror(let id, _, _): id
        default: nil
        }
    }
}

struct Body: Identifiable {
    let id: UUID
    let vertices: [FXVertex]
    let outlines: [FXVertex]
    let finish: Finish
    let material: PhysicalMaterial?
    let minimum: SIMD3<Float>
    let maximum: SIMD3<Float>
    let dimensions: SIMD3<Double>
    let volume: Double
    let centroid: SIMD3<Double>
    var motion: KinematicMotion?
    typealias RaceEnds = (inner: Int,outer: Int,innerLine: Int,outerLine: Int)
    var raceEnds: RaceEnds?
}

/// `Body` inside a view names its own content.
typealias SolidBody = Body

extension Body {
    /// Centre, outward normal and mesh corners of a face, one-based.
    func face(_ number: UInt32) -> (centre: SIMD3<Float>, normal: SIMD3<Float>, corners: [SIMD3<Float>])? {
        var sum = SIMD3<Float>.zero, normal = SIMD3<Float>.zero, corners: [SIMD3<Float>] = []
        var total: Float = 0
        for i in stride(from: 0, to: vertices.count, by: 3) where vertices[i].face + 1 == number {
            let points = (i..<i + 3).map { SIMD3(vertices[$0].x, vertices[$0].y, vertices[$0].z) }
            let cross = simd_cross(points[1] - points[0], points[2] - points[0]), area = simd_length(cross)
            sum += (points[0] + points[1] + points[2]) / 3 * area
            (normal, total) = (normal + cross, total + area)
            corners += points
        }
        guard total > 0 else { return nil }
        // A full turn cancels out and has no direction.
        return (sum / total, simd_length(normal) > total * 1e-3 ? simd_normalize(normal) : .zero, corners)
    }

    var faceNumbers: [UInt32] { Set(vertices.map { $0.face + 1 }).sorted() }

    /// The faces that touch one and are not parallel to it: the walls around a base.
    func walls(beside number: UInt32) -> [UInt32] {
        guard let base = face(number) else { return [] }
        func key(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((p * 1000).rounded(.toNearestOrEven)) }
        let touched = Set(base.corners.map(key))
        return faceNumbers.filter { other in
            guard other != number, let side = face(other), abs(simd_dot(side.normal, base.normal)) < 0.99 else { return false }
            return side.corners.contains { touched.contains(key($0)) }
        }
    }
}

/// Why a step gives no body in this revision. The document keeps the step as it is, to repair it.
struct StepStop: LocalizedError, Equatable {
    enum Cause: Equatable {
        /// Its face or edge is gone, or several could be it.
        case lost, ambiguous
        /// The engine cannot do this to that body.
        case unsupported
        /// Needs the body of this other step, the first one that stopped.
        case dependency(UUID)
    }
    let cause: Cause
    /// One sentence for the user.
    let message: String
    var errorDescription: String? { message }

    static func waiting(for step: Feature) -> StepStop {
        StepStop(cause: .dependency(step.id), message: "Necesita «\(step.title)», que está detenido.")
    }
}

private final class Shape {
    let pointer: OpaquePointer
    /// Without names the body is still good, but nothing on it can have a reference.
    private(set) var names: Result<FaceNames, Error> = .success([])

    /// Estimate of the memory it takes with its names, without the mesh.
    var bytes = 0
    var faces: Int { (try? names.get().count) ?? 1 }

    /// The turns and planes that the numbers of the faces may depend on.
    private(set) var orientation = ""
    /// Turns since then. They keep the numbers, so they only count once another operation changes the faces.
    private var turns: [String] = []

    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { fx_free_shape(pointer) }

    func orient(base: Shape?, tool: Shape?, turn: String?, moved: Bool) {
        let own = turn.map { [$0] } ?? []
        if moved, let base {
            (orientation, turns) = (base.orientation, base.turns + own)
        } else {
            orientation = digest([base, tool].flatMap { ["/", $0?.orientation ?? ""] + ($0?.turns ?? []) } + ["/"] + own)
        }
    }

    func name(_ make: ([FXOrigin]) throws -> FaceNames) {
        names = Result {
            var rows: UnsafePointer<FXOrigin>?, count = 0, error = FXError()
            guard fx_origins(pointer, &rows, &count, &error) != 0 else { throw CADFailure.message("El motor no indicó el origen de las caras.") }
            return try make(Array(UnsafeBufferPointer(start: rows, count: count)))
        }
    }

    private(set) lazy var topology = Result {
        var rows: UnsafePointer<FXEdgeTopology>?, count = 0, error = FXError()
        guard fx_edge_topology(pointer, &rows, &count, &error) != 0 else { throw CADFailure.message("El motor no indicó las aristas.") }
        return try NamedTopology(names: names.get(), edges: UnsafeBufferPointer(start: rows, count: count), orientation: orientation,
                                 points: { [pointer] in Shape.point($0, of: pointer) })
    }

    static func point(_ vertex: UInt32, of pointer: OpaquePointer) -> SIMD3<Double>? {
        var at = FXVector(), error = FXError()
        return fx_vertex_point(pointer, vertex, &at, &error) != 0 ? [at.x, at.y, at.z] : nil
    }

    typealias Solid = (bounds: FXMeasure, vertices: [FXVertex], outlines: [FXVertex], raceEnds: Body.RaceEnds?)
    private var solid: Solid?

    /// What the body looks like and measures, as the window needs it.
    func drawn() throws -> Solid {
        if let solid { return solid }
        var error = FXError(), bounds = FXMeasure(), mesh = FXMesh()
        guard fx_measure(pointer, &bounds, &error) != 0,
              fx_mesh(pointer, 0.05, &mesh, &error) != 0 else { throw Kernel.failure(&error) }
        defer { fx_free_mesh(mesh) }
        let result: Solid = (bounds, Array(UnsafeBufferPointer(start: mesh.vertices, count: mesh.count)),
                             Array(UnsafeBufferPointer(start: mesh.lines, count: mesh.lineCount)),
                             mesh.innerEnd == 0 ? nil : (mesh.innerEnd, mesh.outerEnd, mesh.innerLineEnd, mesh.outerLineEnd))
        solid = result
        return result
    }

    /// For a body that is not in view any more.
    func undraw() { solid = nil }

    var size: Int { bytes + (solid.map { ($0.vertices.count + $0.outlines.count) * MemoryLayout<FXVertex>.stride } ?? 0) }
}

/// Of the whole process: what other threads do meanwhile makes it an estimate.
func bytesInUse() -> Int {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return statistics.size_in_use
}

private extension Placement {
    var turn: String? {
        let angle = degrees.remainder(dividingBy: 360)
        return angle == 0 ? nil : "\(axis.rawValue)\(angle)"
    }
}

private extension Fastener {
    /// `Metric.make` only gives back its last step, so the faces of the ones before go by their number. Those of a thread depend
    /// on its turns, and only hold for the same size and length.
    func names(of input: UInt32, in rows: [FXOrigin], step: UUID, size: Metric, length: Double) -> FaceNames {
        let threaded = input == (self == .nut ? 2 : 1) && self != .washer
        let count = rows.filter { $0.input == input }.map(\.source).max() ?? 0
        return (0..<count).map { [FaceName(step: step, key: "\(self)\(input).\($0)" + (threaded ? "/\(size.rawValue)/\(length)" : ""))] }
    }
}

private extension Operation {
    /// The plane or the turn this step adds. Sizes, distances and positions stay out.
    func turn(sketches: [UUID: Operation]) -> String? {
        switch self {
        case .drill(_, let pattern): pattern.plane.title
        case .pattern(_, _, let pattern): pattern.step.turn
        default: (plane ?? inputs.first.flatMap { sketches[$0]?.plane })?.title
        }
    }

    /// What a role of the engine means in this step. Sides and openings go by their point, not by their place in the profile.
    ///
    /// The kind of solid counts as well: another one put in the same step gives its roles to other faces.
    func role(_ role: UInt32, sketches: [UUID: Operation], region: SketchRegion?) -> String {
        func side(_ i: Int, of sketch: UUID) -> String {
            switch sketches[sketch] {
            case .polygon(let profile):
                // Sides are numbered among the points given to the engine; a path has no loops.
                let ids = region?.vertexIDs ?? profile.loops.first?.vertexIDs ?? profile.vertices.map(\.id)
                return ids.indices.contains(i) ? "s" + digest([ids[i]?.uuidString ?? "\(i)"]) : "\(i)"
            case .path3D(let path):
                return path.points.indices.contains(i) ? "s" + digest([path.points[i].id.uuidString]) : "\(i)"
            case .sketch(_, let circle, _, _, _, _): return (circle ? "circle" : "rectangle") + "\(i)"
            default: return "\(i)"
            }
        }
        let i = Int(role) - 100, hole = Int(role) - 100_000
        switch self {
        case .loft(let a, let b, _) where i >= 0: return side(i / 128, of: a) + side(i % 128, of: b)
        // Side of the section and piece along the path.
        case .profileSweep(let section, _) where i >= 0: return side(i / 256, of: section.sketch) + ".\(i % 256)"
        // Named by what they lie between, so that another order or another guide is another face.
        case .guidedLoft(let sections, let guides):
            if role == 1 { return "a" + digest([sections.first!.sketch.uuidString]) }
            if role == 2 { return "b" + digest([sections.last!.sketch.uuidString]) }
            if guides.isEmpty { return "t\(i)" + digest(sections.map(\.sketch.uuidString)) }
            let pair = i / 4096, guide = i % 4096 / 256
            guard pair + 1 < sections.count, guides.indices.contains(guide) else { return "\(role)" }
            return "g\(i % 256)" + digest([sections[pair].sketch.uuidString, sections[pair + 1].sketch.uuidString, guides[guide].uuidString])
        case .extrude(let id, _), .twoSided(let id, _, _), .relief(let id, _, _), .revolve(let id, _), .sweep(let id, _):
            if hole >= 0 {
                guard case .polygon(let profile) = sketches[id] else { return "\(role)" }
                let ids = region?.boreIDs ?? profile.boreIDs
                guard ids.indices.contains(hole) else { return "\(role)" }
                return "h" + digest([ids[hole].uuidString])
            }
            return i >= 0 ? side(i, of: id) : "\(role)"
        case .bend(let bend):
            // Along the lower face, across the end and back along the upper one. A second bend goes in before the end.
            let last = 2 * bend.folds.count + 1
            return i < 0 ? "\(role)" : i < last ? "lower\(i)" : i == last ? "end" : i == 2 * last + 1 ? "start" : "upper\(2 * last - i)"
        case .box: return "box\(role)"
        case .cylinder: return "cylinder\(role)"
        case .gear: return "gear\(role)"
        case .bearing: return "bearing\(role)"
        default: return "\(role)"
        }
    }
}

private struct MeshEdge: Hashable {
    let start: SIMD3<Float>
    let end: SIMD3<Float>
}

extension Body {
    func nearestEdge(to point: SIMD3<Float>, within tolerance: Float,
                     where shown: (SIMD3<Float>) -> Bool = { _ in true }) -> UInt32? {
        var nearest: UInt32?
        var distance = tolerance * tolerance
        for i in stride(from: 0, to: outlines.count, by: 2) {
            let a = outlines[i], b = outlines[i+1]
            let start = SIMD3(a.x, a.y, a.z)
            let delta = SIMD3(b.x, b.y, b.z) - start
            let squared = length_squared(delta)
            guard squared > 0 else { continue }
            let t = min(1, max(0, dot(point - start, delta) / squared))
            let closest = start + t * delta
            let d = length_squared(point - closest)
            if d < distance, shown(closest) { distance = d; nearest = a.face }
        }
        return nearest
    }

    func isClosedMesh() -> Bool {
        guard !vertices.isEmpty else { return false }
        var edges: Set<MeshEdge> = []
        for index in stride(from: 0, to: vertices.count, by: 3) {
            let triangle = vertices[index..<(index + 3)].map { SIMD3($0.x, $0.y, $0.z) }
            guard Set(triangle).count == 3 else { return false }
            for corner in 0..<3 {
                let edge = MeshEdge(start: triangle[corner], end: triangle[(corner + 1) % 3])
                guard edges.insert(edge).inserted else { return false }
            }
        }
        return edges.allSatisfy { edges.contains(MeshEdge(start: $0.end, end: $0.start)) }
    }
}

enum Kernel {
    static let queue = {
        let queue = DispatchQueue(label: "com.otriform.geometry")
        queue.setSpecific(key: here, value: ())
        return queue
    }()
    private static let here = DispatchSpecificKey<Void>()
    static let maxFileSize = 32 * 1024 * 1024

    /// The last regeneration that finished. The next one only makes again the shapes of the steps that `affected(since:)` gives.
    ///
    /// Only `queue` touches it: anywhere else everything is calculated and nothing kept.
    private struct Kept { let project: Project, shapes: [UUID: Shape], motions: [UUID: KinematicMotion] }
    private static var kept: Kept?
    /// The first steps stay, up to this many bytes, and the rest are made again every time.
    static var keptLimit = 256 * 1024 * 1024
    static var keptBytes: Int { kept?.shapes.values.reduce(0) { $0 + $1.size } ?? 0 }
    /// Steps whose shape the last calculation in `queue` had to make, for the checks.
    private(set) static var made: [UUID] = []
    /// Always empty, but for the check that wants to see a wrong piece when a dependency is missing.
    static var overlooked: Set<UUID> = []

    /// Lets go of a document that was closed.
    static func forget() { queue.async { kept = nil } }

    private static func keep(_ project: Project, _ shapes: [UUID: Shape], _ motions: [UUID: KinematicMotion]) {
        guard DispatchQueue.getSpecific(key: here) != nil else { return }
        var room = keptLimit
        let first = project.features.map(\.id).filter { shapes[$0] != nil }.prefix { id in
            room -= shapes[id]!.size
            return room >= 0
        }
        kept = Kept(project: project.undressed, shapes: Dictionary(uniqueKeysWithValues: first.map { ($0, shapes[$0]!) }), motions: motions)
    }

    static func failure(_ error: inout FXError) -> CADFailure {
        withUnsafePointer(to: &error.message) {
            $0.withMemoryRebound(to: CChar.self, capacity: 512) {
                .message(String(cString: $0))
            }
        }
    }

    private static func withTemporary<T>(_ action: (URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        return try action(folder)
    }

    static func read(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= maxFileSize else {
            throw CADFailure.message("El archivo debe ser regular y tener como máximo 32 MiB.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxFileSize + 1) ?? Data()
        guard data.count <= maxFileSize else { throw CADFailure.message("El archivo supera 32 MiB.") }
        return data
    }

    static func faceTriangles(_ project: Project, support: SketchSupport) throws -> [SIMD2<Double>] {
        let evaluated = try evaluate(project)
        guard let shape = evaluated.shapes[support.body] else { throw CADFailure.message("Falta el soporte.") }
        var frame = FXFrame(), mesh = FXMesh(), error = FXError()
        guard fx_frame(shape.pointer, support.face, &frame, &error) != 0,
              fx_mesh(shape.pointer, 0.05, &mesh, &error) != 0 else { throw failure(&error) }
        defer { fx_free_mesh(mesh) }
        func xyz(_ p: FXVector) -> SIMD3<Double> { [p.x,p.y,p.z] }
        return UnsafeBufferPointer(start: mesh.vertices, count: mesh.count).compactMap { vertex in
            guard vertex.face + 1 == support.face else { return nil }
            let delta = SIMD3<Double>(SIMD3(vertex.x,vertex.y,vertex.z)) - xyz(frame.origin)
            return SIMD2(dot(delta,xyz(frame.u)), dot(delta,xyz(frame.v)))
        }
    }

    static func overlap(_ project: Project, _ a: UUID, _ b: UUID) throws -> Double {
        let result = try evaluate(project)
        var error = FXError()
        var volume = 0.0
        guard a != b, result.visible.contains(a), result.visible.contains(b),
              let first = result.shapes[a], let second = result.shapes[b] else {
            throw CADFailure.message("Selecciona dos cuerpos distintos.")
        }
        defer { withExtendedLifetime(result) {} }
        guard fx_overlap(first.pointer,second.pointer,&volume,&error) != 0 else { throw failure(&error) }
        return volume
    }

    /// The curves of one face or edge of `shape` on the plane of the sketch.
    /// The keys of the result name the edges by their current number.
    private static func curves(_ shape: Shape, face: UInt32, edge: UInt32, of sketch: PolygonSketch, _ shapes: [UUID: Shape]) throws -> ProjectedCurves {
        var frame = FXFrame(), out = FXProjection(), error = FXError()
        if let support = sketch.support {
            guard let base = shapes[support.body] else { throw CADFailure.message("Falta el soporte del boceto.") }
            guard fx_frame(base.pointer, support.face, &frame, &error) != 0 else { throw failure(&error) }
        }
        let done = withUnsafePointer(to: frame) {
            fx_project(shape.pointer, face, edge, sketch.plane.rawValue, sketch.support == nil ? nil : $0, &out, &error)
        }
        guard done != 0 else { throw failure(&error) }
        defer { fx_free_projection(out) }
        func rounded(_ value: Double) -> Double { (value * 1e9).rounded() / 1e9 }
        let points = out.points
        var tags: [Int: [ProjectionTag]] = [:]
        for row in UnsafeBufferPointer(start: out.sources, count: out.sourceCount) {
            tags[Int(row.item), default: []].append(ProjectionTag(edge: Int(row.edge), role: Int(row.role)))
        }
        let pointCount = UnsafeBufferPointer(start: out.chains, count: out.chainCount).reduce(0) { $0 + $1.count }
        let chains = UnsafeBufferPointer(start: out.chains, count: out.chainCount).map { chain in
            let own = Array(UnsafeBufferPointer(start: points! + chain.start, count: chain.count))
            var result = ProjectedCurves.Chain(points: [], arcs: [], keys: own.indices.map { tags[chain.start + $0] ?? [] })
            for (i, p) in own.enumerated() {
                let side = chain.closed != 0 || i+1 < own.count, degrees = side ? atan(p.bulge) * 720 / .pi : 0
                result.points.append(SIMD2(rounded(p.u), rounded(p.v)))
                result.arcs.append(abs(degrees) < 1e-9 ? nil : rounded(degrees))
            }
            if chain.closed != 0, let first = result.points.first {
                result.points.append(first)
                result.arcs.append(nil)
            }
            return result
        }
        let circles = UnsafeBufferPointer(start: out.circles, count: out.circleCount).map { SIMD3(rounded($0.u), rounded($0.v), rounded($0.radius)) }
        return ProjectedCurves(chains: chains, circles: circles, circleKeys: circles.indices.map { tags[pointCount + $0] ?? [] })
            .renumbered { $0 }!
    }

    /// The projected face, or the projected edge and the face that says which way it goes. Zero stands for none.
    private static func numbers(_ projection: SketchProjection, _ topology: NamedTopology) -> (Resolution, face: UInt32, edge: UInt32) {
        if let reference = projection.edge {
            let found = topology.resolve(reference)
            guard case .found(let edge) = found else { return (found, 0, 0) }
            return (found, topology.face(of: edge, as: reference) ?? 0, edge)
        }
        let found = projection.face.map(topology.resolve) ?? .lost
        guard case .found(let face) = found else { return (found, 0, 0) }
        return (found, face, 0)
    }

    /// Where the geometry of a projection is now.
    private static func target(_ sketch: PolygonSketch, _ projection: SketchProjection, _ shapes: [UUID: Shape]) throws -> PolygonSketch {
        func stop(_ cause: StepStop.Cause, _ what: String) -> StepStop { StepStop(cause: cause, message: what + " Reasigna o desvincula la proyección.") }
        do {
            guard let shape = shapes[projection.body] else { throw stop(.lost, "Ya no está el cuerpo proyectado.") }
            let topology = try shape.topology.get()
            let what = projection.edge == nil ? "cara" : "arista"
            let (found, face, edge) = numbers(projection, topology)
            switch found {
            case .found: break
            case .lost: throw stop(.lost, "Ya no existe la \(what) proyectada.")
            case .ambiguous: throw stop(.ambiguous, "No se puede saber cuál es ahora la \(what) proyectada.")
            }
            let now = try curves(shape, face: face, edge: edge, of: sketch, shapes)
            // Each saved edge has to be found, each one a different edge.
            var places: [Int: Int] = [:]
            for (place, reference) in projection.sources.enumerated() {
                guard case .found(let number) = topology.resolve(reference), places.updateValue(place, forKey: Int(number)) == nil else {
                    throw stop(.lost, "Ya no se distingue de qué arista sale la geometría proyectada.")
                }
            }
            // Without a face, an edge with two ends could come either way.
            guard projection.edge == nil || face != 0 || now.chains.isEmpty,
                  let curves = now.renumbered({ places[$0] }).flatMap({ sketch.aligned($0, to: projection) }),
                  let result = sketch.replacing(projection.entities, with: curves) else {
                throw stop(.lost, "La \(what) proyectada ya no tiene la misma forma o no se sabe a qué corresponde cada parte.")
            }
            return result
        } catch let error as StepStop {
            throw error
        } catch {
            throw stop(.lost, "No se pudo proyectar: \(error.localizedDescription)")
        }
    }

    /// Follows every projection to where its body is now. Throws a `StepStop`, and then the sketch stays as it was.
    private static func reproject(_ sketch: inout PolygonSketch, _ shapes: [UUID: Shape]) throws {
        var next = sketch
        for projection in sketch.projections ?? [] { next = try target(next, projection, shapes) }
        var result = sketch
        do { try result.follow(next) }
        catch { throw StepStop(cause: .lost, message: "Con lo proyectado ahora no se cumplen las restricciones. \(error.localizedDescription)") }
        sketch = result
    }

    /// For `Project.projecting`.
    static func projecting(_ project: Project, _ source: ProjectionSource, of body: UUID, into sketch: PolygonSketch,
                           at feature: UUID, replacing: UUID?) throws -> PolygonSketch {
        let shapes = try evaluate(project).shapes
        try project.checkSource(body, of: feature)
        guard let shape = shapes[body] else { throw CADFailure.message("Ese paso no tiene cuerpo ahora.") }
        var result = sketch
        result.identify(in: feature)
        let topology = try shape.topology.get()
        var entry = SketchProjection(body: body)
        let face: UInt32, edge: UInt32
        switch source {
        case .edge(let number):
            let reference = try topology.reference(edge: number)
            entry.edge = reference
            (face, edge) = (topology.face(of: number, as: reference) ?? 0, number)
        case .face(let number):
            entry.face = try topology.reference(face: number)
            (face, edge) = (number, 0)
        }
        var curves = try curves(shape, face: face, edge: edge, of: result, shapes)
        guard edge == 0 || face != 0 || curves.chains.isEmpty else {
            throw CADFailure.message("No se puede saber hacia dónde va esa arista tras un cambio. Proyecta el contorno de una de sus caras.")
        }
        let used = Set((curves.chains.flatMap(\.keys) + curves.circleKeys).joined().map(\.edge)).sorted()
        entry.sources = try used.map { try topology.reference(edge: UInt32($0)) }
        guard let numbered = curves.renumbered({ used.firstIndex(of: $0) }) else { throw CADFailure.message("No se puede proyectar.") }
        curves = numbered
        entry.keys = curves.chains.map(\.keys) + curves.circleKeys.map { [$0] }
        guard let replacing else {
            guard (result.projections?.count ?? 0) < PolygonSketch.maxProjections else {
                throw CADFailure.message("Máximo \(PolygonSketch.maxProjections) proyecciones por boceto.")
            }
            entry.entities = try result.write(curves)
            result.projections = (result.projections ?? []) + [entry]
            return result
        }
        guard let i = result.projections?.firstIndex(where: { $0.id == replacing }) else {
            throw CADFailure.message("La proyección ya no existe.")
        }
        entry.id = replacing
        entry.entities = result.projections![i].entities
        if let target = result.replacing(entry.entities, with: curves) {
            result.projections![i] = entry
            try result.follow(target)
        } else {
            // Another kind of geometry: it takes new names, and what was written about the old ones goes.
            let old = entry.entities
            result.projections![i].entities = []
            for id in old { result.removeContour(id) }
            entry.entities = try result.write(curves)
            result.projections![i] = entry
            try result.solveRelations()
        }
        return result
    }

    /// For `Project.projectionProblems`.
    static func projectionProblems(_ project: Project, _ sketch: PolygonSketch) throws -> [UUID: StepStop] {
        let shapes = try evaluate(project).shapes
        var result: [UUID: StepStop] = [:]
        for projection in sketch.projections ?? [] {
            do { _ = try target(sketch, projection, shapes) }
            catch let stop as StepStop { result[projection.id] = stop }
        }
        return result
    }

    /// Also gives back the project with a reference for every face and edge, and the numbers they have now.
    ///
    /// A step that stops stays as it was, reference included, so it goes on by itself once its face or edge is back.
    /// Shapes of the last regeneration are used again when they would be the same. What the whole project has to meet is always checked.
    private static func evaluate(_ original: Project, anew: Bool = false) throws
        -> (project: Project, shapes: [UUID: Shape], visible: [UUID], motions: [UUID: KinematicMotion], stops: [UUID: StepStop]) {
        var project = original
        guard (1...Project.currentVersion).contains(project.schemaVersion), project.units == "mm", project.features.count <= 512 else {
            throw CADFailure.message("Versión, unidades o cantidad de operaciones incompatibles.")
        }
        try project.configurations?.validate(steps: Set(project.features.map(\.id)))
        try project.resolveFormulas()
        let graph = StepGraph(project)
        try graph.check(project.features)
        let inQueue = DispatchQueue.getSpecific(key: here) != nil, last = inQueue && !anew ? kept : nil
        let affected = last.map { Set(project.undressed.affected(since: $0.project)).subtracting(overlooked) } ?? []
        let before = bytesInUse()
        var shapes: [UUID: Shape] = [:]
        var motions: [UUID: KinematicMotion] = [:]
        var sketches: [UUID: Operation] = [:]
        var seen: Set<UUID> = []
        var visible: [UUID] = []
        var stops: [UUID: StepStop] = [:]
        /// Bodies still in view only because this step, which uses them up, stopped.
        var held: [UUID: Feature] = [:]
        func body(_ id: UUID) throws -> Shape {
            guard visible.contains(id), let shape = shapes[id] else {
                throw CADFailure.message("Referencia a un cuerpo anterior no disponible.")
            }
            return shape
        }
        func input(_ id: UUID) throws -> OpaquePointer { try body(id).pointer }
        func drives(_ wheel: UUID) -> Bool { visible.contains { held[$0] == nil && motions[$0]?.wheel?.driver == wheel } }
        for position in project.features.indices {
            if case .polygon(var profile) = project.features[position].operation {
                profile.identify(in: project.features[position].id)
                project.features[position].operation = .polygon(profile)
                // Also for suppressed steps, which are not validated below.
                do { try profile.checkSplines(); try profile.checkConstraints(); try profile.checkProjections() }
                catch { throw CADFailure.message("\(project.features[position].title) · \(error.localizedDescription)") }
            }
            var feature = project.features[position]
            do {
                guard seen.insert(feature.id).inserted else { throw CADFailure.message("Identificador duplicado.") }
                try feature.material?.validate()
                if graph.suppressedBy[feature.id] != nil { continue }
                let roots = feature.operation.inputs.compactMap { id in
                    stops[id].map { if case .dependency(let first) = $0.cause { first } else { id } }
                }
                if let first = project.features.first(where: { roots.contains($0.id) }) {
                    throw StepStop.waiting(for: first)
                }
                // Otherwise the stopped step could not be repaired any more.
                if let user = (feature.operation.worked + graph.consumed[feature.id]!).lazy.compactMap({ held[$0] }).first {
                    throw CADFailure.message("Ese cuerpo es el que usa «\(user.title)», que está detenido. Repara o elimina antes ese paso.")
                }
                var error = FXError()
                let pointer: OpaquePointer?
                if var selection = feature.operation.selection {
                    let shape = try body(selection.body)
                    try selection.pin { try shape.topology.get() }
                    feature.operation.selection = selection
                    project.features[position] = feature
                }
                let operation = feature.operation
                if let last, let shape = last.shapes[feature.id], !affected.contains(feature.id) {
                    if case .transmission(_, let follower, _) = operation, drives(follower) {
                        throw CADFailure.message("Elige dos engranajes distintos y una segunda rueda libre.")
                    }
                    shapes[feature.id] = shape
                    motions[feature.id] = last.motions[feature.id]
                    visible.removeAll(where: graph.consumed[feature.id]!.contains)
                    visible.append(feature.id)
                    continue
                }
                // Inputs 1 and 2 of the engine.
                var base = operation.base.flatMap { shapes[$0] }
                if case .relief(let sketch, _, _) = operation { base = sketches[sketch]?.base.flatMap { shapes[$0] } }
                let tool = operation.tool.flatMap { shapes[$0] }
                var turn = operation.turn(sketches: sketches)
                var region: SketchRegion?
                func named(_ pointer: OpaquePointer, base: Shape?, tool: Shape? = nil, index: Int? = nil) -> Shape {
                    let shape = Shape(pointer)
                    shape.orient(base: base, tool: tool, turn: turn, moved: operation.repeated != nil)
                    shape.name { rows in
                        try faceNames(rows, base: base?.names.get() ?? [], tool: tool?.names.get() ?? [], step: feature.id, index: index) {
                            operation.role($0, sketches: sketches, region: region)
                        }
                    }
                    return shape
                }
                func center(_ shape: OpaquePointer) throws -> SIMD3<Double> {
                    var m = FXMeasure()
                    guard fx_measure(shape,&m,&error) != 0 else { throw failure(&error) }
                    return (SIMD3(m.min.0,m.min.1,m.min.2)+SIMD3(m.max.0,m.max.1,m.max.2))/2
                }
                switch feature.operation {
                case .box(let x, let y, let z):
                    pointer = fx_box(x, y, z, &error)
                case .cylinder(let r, let h):
                    pointer = fx_cylinder(r, h, &error)
                case .ellipse(_, let u, let v, let a, let b):
                    guard [u,v].allSatisfy({ abs($0) <= 10000 }),
                          [a,b].allSatisfy({ (0.001...10000).contains($0) }) else {
                        throw CADFailure.message("Posición o semiejes fuera de rango.")
                    }
                    sketches[feature.id] = feature.operation
                    continue
                case .path3D(let path):
                    guard path.withEnginePath({ fx_validate_path3($0, &error) }) != 0 else { throw failure(&error) }
                    sketches[feature.id] = feature.operation
                    continue
                case .sketch(_, let circle, let u, let v, let a, let b):
                    guard [u, v].allSatisfy({ $0.isFinite && abs($0) <= 10000 }),
                          [a, circle ? a : b].allSatisfy({ $0.isFinite && (0.001...10000).contains($0) }) else {
                        throw CADFailure.message("Posición o dimensiones de boceto fuera de rango.")
                    }
                    sketches[feature.id] = feature.operation
                    continue
                case .polygon(var profile):
                    if profile.projections != nil {
                        try reproject(&profile, shapes)
                        feature.operation = .polygon(profile)
                        project.features[position] = feature
                    }
                    try profile.validate()
                    if let support = profile.support {
                        var frame = FXFrame()
                        guard fx_frame(try input(support.body), support.face, &frame, &error) != 0
                        else { throw failure(&error) }
                    }
                    if profile.isPath {
                        let path = profile.points, curves = profile.pathSplines
                        let valid = curves.isEmpty ? fx_validate_path(profile.plane.rawValue,path,path.count,&error)
                            : PolygonSketch.withEngineLoops([path], [curves]) { fx_validate_curve_path(profile.plane.rawValue, $0, &error) }
                        guard valid != 0 else { throw failure(&error) }
                    } else { _ = try profile.nesting() }
                    sketches[feature.id] = feature.operation
                    continue
                case .extrude(let id, let forward), .twoSided(let id, let forward, _):
                    let reverse: Double
                    if case .twoSided(_, _, let depth) = feature.operation {
                        guard depth >= 0.001, forward >= 0.001 else { throw CADFailure.message("Usa profundidades positivas.") }
                        reverse = depth
                    } else { reverse = 0 }
                    let height = forward + reverse
                    let raw: OpaquePointer?
                    let direction: Plane
                    switch sketches[id] {
                    case .ellipse(let plane, let u, let v, let a, let b):
                        direction = plane
                        raw = fx_ellipse(plane.rawValue,u,v,a,b,height,&error)
                    case .sketch(let plane, let circle, let u, let v, let w, let l):
                        direction = plane
                        raw = fx_extrude(plane.rawValue, circle ? 1 : 0, u, v, w, l, height, &error)
                    case .polygon(let profile):
                        guard !profile.isPath, profile.support == nil else { throw CADFailure.message("Usa relieve o corte sobre la cara.") }
                        direction = profile.plane
                        region = try profile.solid(feature.regions)
                        if let region {
                            raw = region.withLoops { fx_extrude_region(direction.rawValue, $0, $1, region.bores, region.bores.count, height, &error) }
                        } else {
                            let outline = profile.points, holes = profile.bores
                            raw = fx_extrude_polygon(direction.rawValue, outline, outline.count, holes, holes.count, height, &error)
                        }
                    default: throw CADFailure.message("El boceto de la extrusión no existe.")
                    }
                    if reverse > 0, let raw {
                        base = named(raw, base: nil)
                        pointer = fx_transform(raw,direction == .yz ? -reverse : 0,
                                               direction == .xz ? -reverse : 0,direction == .xy ? -reverse : 0,2,0,&error)
                    } else { pointer = raw }
                case .relief(let id, let depth, let subtract):
                    guard case .polygon(let profile) = sketches[id], let support = profile.support
                    else { throw CADFailure.message("Selecciona un boceto sobre cara.") }
                    let target = try input(support.body), cut: Int32 = subtract ? 1 : 0
                    region = try profile.solid(feature.regions)
                    if let region {
                        pointer = region.withLoops {
                            fx_relief_region(target, support.face, $0, $1, region.bores, region.bores.count, depth, cut, &error)
                        }
                    } else {
                        let outline = profile.points, holes = profile.bores
                        pointer = fx_relief(target, support.face, outline, outline.count, holes, holes.count, depth, cut, &error)
                    }
                    visible.removeAll { $0 == support.body }
                case .press(let id, let face, let distance, _):
                    pointer = fx_press(try input(id),face,distance,&error)
                    visible.removeAll { $0 == id }
                case .bend(let bend):
                    let profile = try bend.profile()
                    let outline = profile.points
                    pointer = fx_extrude_polygon(0,outline,outline.count,nil,0,bend.width,&error)
                case .bearing(let bearing):
                    guard (3...48).contains(bearing.count) else { throw CADFailure.message("Usa entre 3 y 48 bolas.") }
                    pointer = fx_bearing(bearing.bore,bearing.outer,bearing.width,bearing.ball,Int32(bearing.count),&error)
                    motions[feature.id] = .bearing(bearing,.zero)
                case .transmission(let driver, let follower, let angle):
                    _ = try input(driver)
                    let second = try input(follower)
                    guard driver != follower, let first = motions[driver]?.wheel, let wheel = motions[follower]?.wheel,
                          !drives(follower) else {
                        throw CADFailure.message("Elige dos engranajes distintos y una segunda rueda libre.")
                    }
                    let target = try wheel.driven(by: first,id: driver,angle: angle)
                    let move = try wheel.placement(to: target,about: center(second))
                    turn = move.turn
                    pointer = fx_transform(second,move.x,move.y,move.z,2,move.degrees,&error)
                    motions[feature.id] = .gear(target)
                    visible.removeAll { $0 == follower }
                case .gear(let gear):
                    motions[feature.id] = .gear(GearPose(gear: gear))
                    guard (18...120).contains(gear.teeth) else { throw CADFailure.message("Usa de 18 a 120 dientes.") }
                    pointer = fx_gear(Int32(gear.teeth),gear.module,gear.thickness,gear.bore,&error)
                case .joint(let fixed, let moving, let joint):
                    guard fixed != moving else { throw CADFailure.message("Selecciona dos cuerpos distintos.") }
                    let anchor = try input(fixed), part = try input(moving)
                    let origin = try center(anchor)
                    let motion = try joint.motion(fixed: origin,moving: center(part))
                    turn = motion.turn
                    motions[feature.id] = .joint(joint,origin+joint.pivotOffset)
                    pointer = fx_transform(part,motion.x,motion.y,motion.z,motion.axis.index,motion.degrees,&error)
                    visible.removeAll { $0 == moving }
                case .hardware(let part, let size, let length):
                    pointer = size.make(part,length: length,error: &error)
                case .loft(let from, let to, let height):
                    // A loft takes one contour without holes; construction geometry does not count.
                    func section(_ id: UUID) -> PolygonSketch? {
                        guard case .polygon(let profile) = sketches[id] else { return sketches[id]?.section }
                        return profile.support == nil && profile.loops.count == 1 && profile.bores.isEmpty ? profile : nil
                    }
                    guard from != to, let a = section(from), let b = section(to), a.plane == b.plane
                    else { throw CADFailure.message("Elige dos perfiles de un solo contorno y sin huecos en el mismo plano.") }
                    guard a.loops[0].splines.isEmpty, b.loops[0].splines.isEmpty else {
                        throw CADFailure.message("La transición no admite splines. Usa perfiles de rectas y arcos.")
                    }
                    let first = a.loops[0].points, last = b.loops[0].points
                    pointer = fx_loft(a.plane.rawValue,first,first.count,last,last.count,height,&error)
                case .profileSweep, .guidedLoft:
                    let placed = try operation.sections.map { use in
                        try Freeform.place(use, in: sketches) { support in
                            var frame = FXFrame()
                            guard let shape = shapes[support.body], fx_frame(shape.pointer, support.face, &frame, &error) != 0
                            else { throw CADFailure.message("Falta la cara de apoyo de una sección.") }
                            return frame
                        }
                    }
                    if case .profileSweep(_, let path) = operation {
                        pointer = try Freeform.withSections(placed, starts: [-1]) { sections in
                            try Freeform.withRoutes([path], in: sketches) { routes in
                                var section = sections[0], route = routes[0]
                                return fx_profile_sweep(&section, &route, &error)
                            }
                        }
                    } else if case .guidedLoft(_, let guides) = operation {
                        guard Set(guides).count == guides.count else { throw CADFailure.message("Una guía está repetida.") }
                        pointer = try Freeform.withSections(placed, starts: placed.starts()) { sections in
                            try Freeform.withRoutes(guides, in: sketches) { routes in
                                fx_guided_loft(sections, sections.count, routes, routes.count, &error)
                            }
                        }
                    } else { preconditionFailure("Checked by the case") }
                case .sweep(let id, let radius):
                    if case .path3D(let path) = sketches[id] {
                        pointer = path.withEnginePath { fx_sweep3($0, radius, &error) }
                        break
                    }
                    guard case .polygon(let path) = sketches[id], path.support == nil, path.bores.isEmpty
                    else { throw CADFailure.message("Elige un perfil libre sin huecos en un plano principal.") }
                    guard path.isPath || path.loops.count == 1 else {
                        throw StepStop(cause: .ambiguous, message: "El barrido recorre un solo contorno y el perfil tiene \(path.loops.count). Usa otro perfil o deja uno solo.")
                    }
                    let outline = path.isPath ? path.points : path.loops[0].points
                    let curves = path.isPath ? path.pathSplines : path.loops[0].splines
                    if curves.isEmpty {
                        pointer = fx_sweep(path.plane.rawValue,outline,outline.count,radius,&error)
                    } else {
                        guard path.isPath else {
                            throw CADFailure.message("El barrido de un perfil cerrado no admite splines. Usa una trayectoria abierta.")
                        }
                        pointer = PolygonSketch.withEngineLoops([outline], [curves]) {
                            fx_sweep_curve(path.plane.rawValue, $0, radius, &error)
                        }
                    }
                case .mate(let fixed, let moving, let axis, let gap):
                    guard fixed != moving else { throw CADFailure.message("Elige dos cuerpos distintos.") }
                    let first = try input(fixed), second = try input(moving)
                    var a = FXMeasure(), b = FXMeasure()
                    guard fx_measure(first,&a,&error) != 0, fx_measure(second,&b,&error) != 0 else { throw failure(&error) }
                    let lowA = SIMD3(a.min.0,a.min.1,a.min.2), highA = SIMD3(a.max.0,a.max.1,a.max.2)
                    let lowB = SIMD3(b.min.0,b.min.1,b.min.2), highB = SIMD3(b.max.0,b.max.1,b.max.2)
                    var shift = (lowA+highA-lowB-highB)/2
                    let i = Int(axis.index)
                    shift[i] = highA[i] - lowB[i] + gap
                    pointer = fx_transform(second,shift.x,shift.y,shift.z,2,0,&error)
                    visible.removeAll { $0 == moving }
                case .revolve(let id, let angle):
                    guard case .polygon(let profile) = sketches[id], !profile.isPath, profile.support == nil
                    else { throw CADFailure.message("Selecciona un perfil libre en un plano principal.") }
                    region = try profile.solid(feature.regions)
                    if let region {
                        pointer = region.withLoops { fx_revolve_region(profile.plane.rawValue, $0, $1, region.bores, region.bores.count, angle, &error) }
                    } else {
                        let outline = profile.points, holes = profile.bores
                        pointer = fx_revolve(profile.plane.rawValue, outline, outline.count, holes, holes.count, angle, &error)
                    }
                case .mirror(let id, let plane, let offset):
                    pointer = fx_mirror(try input(id),plane.rawValue,offset,&error)
                case .drill(let id, let pattern):
                    let start = try body(id)
                    var result: Shape?
                    for (i, center) in try pattern.centers().enumerated() {
                        let previous = result ?? start
                        let hole = withExtendedLifetime(previous) {
                            if let outer = pattern.countersink {
                                return fx_countersink(previous.pointer,center.x,center.y,pattern.diameter,
                                                      outer,pattern.plane.rawValue,&error)
                            }
                            return fx_hole(previous.pointer,center.x,center.y,pattern.diameter,pattern.plane.rawValue,&error)
                        }
                        guard let next = hole
                        else { throw failure(&error) }
                        result = named(next, base: previous, index: pattern.index(i))
                    }
                    guard let result else { throw CADFailure.message("Patrón vacío.") }
                    shapes[feature.id] = result
                    visible.removeAll { $0 == id }
                    visible.append(feature.id)
                    continue
                case .hole(let id, let plane, let u, let v, let d):
                    pointer = fx_hole(try input(id), u, v, d, plane.rawValue, &error)
                    visible.removeAll { $0 == id }
                case .detail(let id, let detail, let size):
                    let base = try input(id)
                    if detail.kind == .shell {
                        guard detail.edge == 0 else { throw CADFailure.message("Selecciona una cara para vaciar.") }
                        guard fx_has_splines(base) == 0 else {
                            throw StepStop(cause: .unsupported, message: "No se puede vaciar un cuerpo con splines. Usa rectas y arcos en su boceto o quita este vaciado.")
                        }
                        pointer = fx_shell(base, detail.face, size, &error)
                    } else {
                        switch detail.kind {
                        case .fillet, .chamfer:
                            pointer = fx_edges(base, detail.face, detail.edge, detail.kind == .chamfer ? 1 : 0, size, &error)
                        case .variableFillet, .asymmetricChamfer:
                            guard let other = detail.second, detail.edge != 0, detail.face == 0, let at = detail.anchorNumber else {
                                throw CADFailure.message("\(detail.kind.title) necesita una sola arista y dos medidas.")
                            }
                            pointer = detail.kind == .variableFillet ? fx_fillet_linear(base, detail.edge, at, size, other, &error)
                                : fx_chamfer_distances(base, detail.edge, at, size, other, &error)
                            // The step stops instead of the document failing: it works again once the measures fit.
                            if pointer == nil { throw StepStop(cause: .unsupported, message: failure(&error).localizedDescription) }
                        case .draft:
                            guard detail.face != 0, detail.edge == 0, let walls = detail.walls, !walls.isEmpty else {
                                throw CADFailure.message("El desmoldeo necesita una cara neutra y al menos una pared.")
                            }
                            let faces = walls.map(\.face)
                            pointer = fx_draft_faces(base, detail.face, faces, faces.count, detail.outward == true ? -size : size, &error)
                            if pointer == nil { throw StepStop(cause: .unsupported, message: failure(&error).localizedDescription) }
                        case .rib:
                            guard detail.face != 0, detail.edge == 0, let id = detail.path else {
                                throw CADFailure.message("La nervadura necesita una cara de apoyo y un trazado.")
                            }
                            guard case .polygon(let path) = sketches[id], path.isPath else {
                                throw StepStop(cause: .unsupported, message: "El trazado de la nervadura debe ser un camino abierto.")
                            }
                            pointer = PolygonSketch.withEngineLoops([path.points], [path.pathSplines]) {
                                fx_rib(base, detail.face, $0, size, Int32(detail.side ?? 0), detail.reversed == true ? 1 : 0, detail.second ?? 0, &error)
                            }
                            if pointer == nil { throw StepStop(cause: .unsupported, message: failure(&error).localizedDescription) }
                        case .shell: preconditionFailure("Handled above")
                        }
                    }
                    visible.removeAll { $0 == id }
                case .featurePattern(let seedID, let pattern):
                    guard let seed = project.features.first(where: { $0.id == seedID }), seed.operation.repeatable else {
                        throw StepStop(cause: .unsupported, message: "Solo se repiten perforaciones, cortes, relieves y nervaduras.")
                    }
                    // The body the original was made on. It depends on it, so a change there reaches this step too.
                    func before(_ id: UUID?) throws -> Shape {
                        guard let id, let shape = shapes[id] else { throw CADFailure.message("Falta la pieza de la operación original.") }
                        return shape
                    }
                    func made(_ pointer: OpaquePointer?) throws -> OpaquePointer {
                        guard let pointer else { throw failure(&error) }
                        return pointer
                    }
                    /// The outward normal and the origin of a face.
                    func frame(_ shape: Shape, _ face: UInt32) throws -> (origin: SIMD3<Double>, normal: SIMD3<Double>) {
                        var frame = FXFrame()
                        guard fx_frame(shape.pointer, face, &frame, &error) != 0 else { throw failure(&error) }
                        let u = SIMD3(frame.u.x, frame.u.y, frame.u.z), v = SIMD3(frame.v.x, frame.v.y, frame.v.z)
                        return (SIMD3(frame.origin.x, frame.origin.y, frame.origin.z), simd_cross(u, v))
                    }
                    let pre: Shape, raw: OpaquePointer
                    var cuts = true, way = SIMD3<Double>.zero, upTo: SIMD3<Double>?
                    switch seed.operation {
                    case .hole(let id, let plane, let u, let v, let diameter):
                        pre = try before(id)
                        raw = try made(fx_hole_tool(pre.pointer, u, v, diameter, plane.rawValue, &error))
                    case .relief(let sketch, let depth, let subtract):
                        guard case .polygon(let profile) = sketches[sketch], let support = profile.support
                        else { throw CADFailure.message("El boceto del original no está disponible.") }
                        pre = try before(support.body)
                        let target = pre.pointer, cut: Int32 = subtract ? 1 : 0
                        if let solid = try profile.solid(seed.regions) {
                            raw = try made(solid.withLoops { fx_relief_tool(target, support.face, $0, $1, solid.bores, solid.bores.count, depth, cut, &error) })
                        } else {
                            let bores = profile.bores
                            raw = try made(PolygonSketch.withEngineLoops([profile.points], [[]]) {
                                fx_relief_tool(target, support.face, $0, 1, bores, bores.count, depth, cut, &error)
                            })
                        }
                        cuts = subtract
                        way = try frame(pre, support.face).normal * (subtract ? -1 : 1)
                    case .detail(let id, let detail, let size):
                        pre = try before(id)
                        guard let pathID = detail.path, case .polygon(let path) = sketches[pathID] else {
                            throw CADFailure.message("El trazado del original no está disponible.")
                        }
                        let target = pre.pointer
                        raw = try made(PolygonSketch.withEngineLoops([path.points], [path.pathSplines]) {
                            fx_rib_tool(target, detail.face, $0, size, Int32(detail.side ?? 0), detail.reversed == true ? 1 : 0, detail.second ?? 0, &error)
                        })
                        let support = try frame(pre, detail.face)
                        way = support.normal * (detail.reversed == true ? -1 : 1)
                        cuts = false
                        if detail.second == nil { upTo = support.origin }
                    default: preconditionFailure("Checked above")
                    }
                    let original = named(raw, base: nil)
                    let motions = try pattern.motions(curve: pattern.path.flatMap { sketches[$0] })
                    var result = try body(seedID)
                    var reference = 0.0
                    for (i, motion) in motions.enumerated() {
                        do {
                            var placed = named(try made(fx_move(original.pointer, motion, &error)), base: original)
                            let turned = { (p: SIMD3<Double>, point: Double) in SIMD3<Double>(
                                motion[0] * p.x + motion[1] * p.y + motion[2] * p.z + motion[3] * point,
                                motion[4] * p.x + motion[5] * p.y + motion[6] * p.z + motion[7] * point,
                                motion[8] * p.x + motion[9] * p.y + motion[10] * p.z + motion[11] * point) }
                            let direction = turned(way, 0)
                            if let upTo {
                                let origin = turned(upTo, 1)
                                placed = named(try made(fx_up_to(placed.pointer, pre.pointer,
                                                                 FXVector(x: origin.x, y: origin.y, z: origin.z),
                                                                 FXVector(x: direction.x, y: direction.y, z: direction.z), &error)), base: placed)
                            }
                            // How much of the part is behind it: a copy that hangs off the edge has less than the original.
                            let back = cuts ? .zero : direction * -0.01
                            let probe = Shape(try made(fx_move(placed.pointer, [1, 0, 0, back.x, 0, 1, 0, back.y, 0, 0, 1, back.z], &error)))
                            var shared = 0.0
                            guard fx_overlap(probe.pointer, pre.pointer, &shared, &error) != 0 else { throw failure(&error) }
                            if i == 0 { reference = shared; continue }
                            guard shared >= reference * (1 - 1e-6) - 1e-9 else { throw CADFailure.message("La copia se sale de la pieza.") }
                            let previous = result
                            let next = try made(withExtendedLifetime((previous, placed)) {
                                cuts ? fx_cut(previous.pointer, placed.pointer, &error) : fx_fuse(previous.pointer, placed.pointer, &error)
                            })
                            result = named(next, base: previous, tool: placed, index: i)
                            var old = FXMeasure(), new = FXMeasure()
                            guard fx_measure(previous.pointer, &old, &error) != 0, fx_measure(result.pointer, &new, &error) != 0
                            else { throw failure(&error) }
                            guard abs(new.volume - old.volume) > 1e-9 else { throw CADFailure.message("La copia no cambia la pieza.") }
                        } catch { throw StepStop(cause: .unsupported, message: "Instancia \(i + 1): \(error.localizedDescription)") }
                    }
                    pointer = fx_move(result.pointer, [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0], &error)
                    base = result
                    visible.removeAll { $0 == seedID }
                case .pattern(let baseID, let toolID, let pattern):
                    guard baseID != toolID else { throw CADFailure.message("Selecciona dos cuerpos distintos.") }
                    guard (2...128).contains(pattern.count) else { throw CADFailure.message("Usa entre 2 y 128 repeticiones.") }
                    let origin = try body(baseID), part = try body(toolID)
                    let middle = try center(part.pointer)
                    var result: Shape?
                    for i in 0..<pattern.count {
                        let move = pattern.placement(i).resolved(about: middle)
                        guard let copy = fx_transform(part.pointer, move.x, move.y, move.z, move.axis.index, move.degrees, &error)
                        else { throw failure(&error) }
                        let placed = named(copy, base: part), previous = result ?? origin
                        let next = withExtendedLifetime((previous, placed)) {
                            pattern.subtract ? fx_cut(previous.pointer, placed.pointer, &error)
                                : fx_fuse(previous.pointer, placed.pointer, &error)
                        }
                        guard let next else { throw CADFailure.message("Repetición \(i + 1): \(failure(&error).localizedDescription)") }
                        result = named(next, base: previous, tool: placed, index: i)
                    }
                    shapes[feature.id] = result
                    visible.removeAll { $0 == baseID || $0 == toolID }
                    visible.append(feature.id)
                    continue
                case .transform(let id, let requested):
                    let motion = try requested.pivot == nil ? requested : requested.resolved(about: center(input(id)))
                    turn = motion.turn
                    pointer = fx_transform(try input(id), motion.x, motion.y, motion.z,
                                           motion.axis.index, motion.degrees, &error)
                    if motion.axis == .z || motion.degrees == 0 {
                        if let wheel = motions[id]?.wheel {
                            motions[feature.id] = .gear(try wheel.transformed(motion,about: center(input(id))))
                        } else if case .bearing(let bearing,let origin) = motions[id] {
                            motions[feature.id] = .bearing(bearing,origin+SIMD3(motion.x,motion.y,motion.z))
                        }
                    }
                    if !motion.copy { visible.removeAll { $0 == id } }
                case .cut(let base, let tool), .fuse(let base, let tool), .common(let base, let tool):
                    guard base != tool else { throw CADFailure.message("Selecciona dos cuerpos distintos.") }
                    let a = try input(base), b = try input(tool)
                    switch feature.operation {
                    case .fuse: pointer = fx_fuse(a, b, &error)
                    case .common: pointer = fx_common(a, b, &error)
                    default: pointer = fx_cut(a, b, &error)
                    }
                    visible.removeAll { $0 == base || $0 == tool }
                case .imported(let data):
                    guard data.count <= maxFileSize else { throw CADFailure.message("B-Rep demasiado grande.") }
                    pointer = try withTemporary { folder in
                        let file = folder.appendingPathComponent("base.brep")
                        try data.write(to: file)
                        return fx_import(file.path, 1, &error)
                    }
                }
                guard let pointer else { throw failure(&error) }
                let shape = named(pointer, base: base, tool: tool)
                if case .hardware(let part, let size, let length) = operation {
                    shape.name { rows in
                        try faceNames(rows, base: part.names(of: 1, in: rows, step: feature.id, size: size, length: length),
                                      tool: part.names(of: 2, in: rows, step: feature.id, size: size, length: length), step: feature.id) { "\(part)\($0)" }
                    }
                }
                shapes[feature.id] = shape
                visible.append(feature.id)
            } catch let stop as StepStop {
                stops[feature.id] = stop
                for id in graph.consumed[feature.id]! { held[id] = feature }
            } catch {
                throw CADFailure.message("\(feature.title) · \(error.localizedDescription)")
            }
        }
        let new = project.features.map(\.id).filter { shapes[$0] != nil && shapes[$0] !== last?.shapes[$0] }
        // Asking after every step would take longer than some of them. What is freed meanwhile hides part of a small step, so a face
        // counts at least for what it takes up in the engine: some 3 KB, or 113 MiB in a plate with 256 holes.
        let faces = new.reduce(1) { $0 + shapes[$1]!.faces }, each = max(3000, (bytesInUse() - before) / faces)
        for id in new { shapes[id]!.bytes = each * shapes[id]!.faces }
        if inQueue { made = new }
        for id in visible where held[id] == nil {
            if let driver = motions[id]?.wheel?.driver, !visible.contains(driver) {
                throw CADFailure.message("La rueda motriz cambió de operación. Edita su posición antes del acoplamiento.")
            }
        }
        return (project, shapes, visible, motions, stops)
    }

    /// Centers of the envelopes, also of bodies that later steps used up.
    static func centers(_ project: Project) throws -> (UUID) throws -> SIMD3<Double> {
        let evaluated = try evaluate(project), shapes = evaluated.shapes
        return { id in
            if evaluated.stops[id] != nil {
                throw CADFailure.message("Una de las piezas iguales está detenida. Repárala antes o cambia solo esta pieza.")
            }
            guard let shape = shapes[id] else { throw CADFailure.message("Cuerpo no disponible.") }
            var m = FXMeasure(), error = FXError()
            guard fx_measure(shape.pointer, &m, &error) != 0 else { throw failure(&error) }
            return (SIMD3(m.min.0, m.min.1, m.min.2) + SIMD3(m.max.0, m.max.1, m.max.2)) / 2
        }
    }

    static func bodies(_ project: Project) throws -> [Body] { try regenerate(project).bodies }

    /// The project with its references and current numbers, which is the one to keep, its bodies and the steps without one.
    ///
    /// `shown` is the project being changed. Fails if a step that it does not have stops, or one of those in `needed`.
    static func regenerate(_ project: Project, from shown: Project? = nil, needed: Set<UUID> = []) throws
        -> (project: Project, bodies: [Body], stops: [UUID: StepStop]) {
        if let shown {
            try project.checkNumbers(since: shown)
            try project.checkSharedFormulas(since: shown)
        }
        let evaluated = try evaluate(project)
        if let shown {
            let old = Set(shown.features.map(\.id))
            let inactive = project.features.contains { $0.suppressed == true } ? StepGraph(project).suppressedBy : [:]
            for feature in project.features where needed.contains(feature.id) || !old.contains(feature.id) {
                if feature.suppressed != true, let id = inactive[feature.id], let cause = project.features.first(where: { $0.id == id }) {
                    throw CADFailure.message("Reactiva «\(cause.title)» antes de usar este paso.")
                }
                if let stop = evaluated.stops[feature.id] { throw CADFailure.message("\(feature.title) · \(stop.message)") }
            }
        }
        var finishes: [UUID: Finish] = [:]
        var materials: [UUID: PhysicalMaterial] = [:]
        for feature in project.features {
            let source = feature.operation.base
            finishes[feature.id] = feature.finish ?? source.flatMap { finishes[$0] }
            var inherited = source.flatMap { materials[$0] }
            // A union of different materials has no single density, so it needs an explicit one.
            switch feature.operation {
            case .fuse(_, let tool): if materials[tool] != inherited { inherited = nil }
            case .pattern(_, let tool, let pattern): if !pattern.subtract, materials[tool] != inherited { inherited = nil }
            default: break
            }
            materials[feature.id] = feature.material ?? inherited
        }
        let bodies = try evaluated.visible.map { id in
            guard let shape = evaluated.shapes[id] else { throw CADFailure.message("Cuerpo no disponible.") }
            let (bounds, vertices, outlines, raceEnds) = try shape.drawn()
            let low = SIMD3(bounds.min.0, bounds.min.1, bounds.min.2)
            let high = SIMD3(bounds.max.0, bounds.max.1, bounds.max.2)
            return Body(id: id, vertices: vertices, outlines: outlines, finish: finishes[id] ?? .steel, material: materials[id],
                        minimum: SIMD3<Float>(low), maximum: SIMD3<Float>(high),
                        dimensions: high - low, volume: bounds.volume,
                        centroid: SIMD3(bounds.center.0,bounds.center.1,bounds.center.2), motion: evaluated.motions[id],
                        raceEnds: raceEnds)
        }
        for (id, shape) in evaluated.shapes where !evaluated.visible.contains(id) { shape.undraw() }
        keep(evaluated.project, evaluated.shapes, evaluated.motions)
        return (evaluated.project, bodies, evaluated.stops)
    }

    /// Where the ends or faces of the chosen edge are, to mark and to swap them.
    static func sides(of selection: Selection, in project: Project) throws -> [DetailSide] {
        guard let anchoring = selection.anchoring, let shape = try evaluate(project).shapes[selection.body] else { return [] }
        let numbers = try shape.topology.get().sides(of: selection.edge, anchoring)
        if anchoring == .ends { return numbers.compactMap { n in Shape.point(n, of: shape.pointer).map { DetailSide(number: n, at: $0) } } }
        let vertices = try shape.drawn().vertices
        return numbers.compactMap { n in
            let points = vertices.filter { $0.face + 1 == n }.map { SIMD3(Double($0.x), Double($0.y), Double($0.z)) }
            return points.isEmpty ? nil : DetailSide(number: n, at: points.reduce(.zero, +) / Double(points.count))
        }
    }

    /// Gives a reference to the number in an operation, taken from the body as `project` shows it.
    static func pinning(_ project: Project) throws -> (Operation) throws -> Operation {
        let shapes = try evaluate(project).shapes
        return { operation in
            guard var selection = operation.selection else { return operation }
            guard let shape = shapes[selection.body] else { throw CADFailure.message("Ese paso no tiene cuerpo ahora.") }
            try selection.pin { try shape.topology.get() }
            guard selection.isPinned else {
                throw CADFailure.message(selection.edge == 0 ? "La cara \(selection.face) no existe o no se puede seguir."
                                         : "La arista \(selection.edge) no existe o no se puede seguir.")
            }
            var result = operation
            result.selection = selection
            return result
        }
    }

    static let catiaConverter = URL.applicationSupportDirectory.appending(path: "Otriform/catia-convert")

    private static func convertCATIA(_ input: URL, to output: URL, using converter: URL) throws -> Data {
        guard FileManager.default.isExecutableFile(atPath: converter.path) else {
            throw CADFailure.message("Falta el conversor de CATIA V5 en \(converter.path). También puedes abrir o exportar STEP y usar Guardar como en CATIA.")
        }
        let task = Process()
        task.executableURL = converter
        task.arguments = [input.path, output.path]
        task.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in finished.signal() }
        try task.run()
        guard finished.wait(timeout: .now() + 180) == .success else {
            task.terminate()
            throw CADFailure.message("El conversor de CATIA tardó más de tres minutos.")
        }
        guard task.terminationReason == .exit, task.terminationStatus == 0,
              FileManager.default.fileExists(atPath: output.path) else {
            throw CADFailure.message("Falló la conversión CATIA V5. Revisa el conversor y las piezas vinculadas al ensamble.")
        }
        let data = try read(output)
        guard !data.isEmpty else { throw CADFailure.message("El conversor de CATIA generó un archivo vacío.") }
        return data
    }

    static func openCAD(_ url: URL, converter: URL = catiaConverter) throws -> Project {
        try withTemporary { folder in
            let step = folder.appendingPathComponent("model.step")
            switch url.pathExtension.lowercased() {
            case "catpart", "catproduct":
                // Keep the original path so CATIA can resolve relative product references.
                _ = try read(url)
                _ = try convertCATIA(url, to: step, using: converter)
            case "step", "stp":
                try read(url).write(to: step)
            default: throw CADFailure.message("Formato CAD desconocido.")
            }
            var error = FXError()
            let count = fx_split_step(step.path, folder.path, &error)
            guard count > 0 else { throw failure(&error) }
            var project = Project(), total = 0
            for index in 0..<count {
                let data = try read(folder.appendingPathComponent("\(index).brep"))
                total += data.count
                guard total <= maxFileSize else { throw CADFailure.message("El ensamble supera 32 MiB.") }
                project.features.append(Feature(operation: .imported(data)))
            }
            guard try JSONEncoder().encode(project).count <= maxFileSize else {
                throw CADFailure.message("El documento convertido supera 32 MiB.")
            }
            return project
        }
    }

    static func exportCATPart(_ project: Project, body: UUID, converter: URL = catiaConverter) throws -> Data {
        try withTemporary { folder in
            let step = folder.appendingPathComponent("source.step")
            let part = folder.appendingPathComponent("Pieza.CATPart")
            try export(project, body: body, stl: false, deflection: 0.05).write(to: step)
            let data = try convertCATIA(step, to: part, using: converter)
            guard !data.starts(with: "ISO-10303-21".utf8) else {
                throw CADFailure.message("El conversor devolvió STEP en lugar de CATPart.")
            }
            let check = try convertCATIA(part, to: folder.appendingPathComponent("check.step"), using: converter)
            _ = try importSTEP(check)
            return data
        }
    }

    static func importSTEP(_ data: Data) throws -> Data {
        try withTemporary { folder in
            let input = folder.appendingPathComponent("input.step")
            let output = folder.appendingPathComponent("base.brep")
            try data.write(to: input)
            var error = FXError()
            guard let pointer = fx_import(input.path, 0, &error) else { throw failure(&error) }
            let shape = Shape(pointer)
            guard fx_export(shape.pointer, output.path, 2, 0.05, &error) != 0 else { throw failure(&error) }
            return try read(output)
        }
    }

    /// Calculated from nothing, so that a file never depends on the edits before it.
    private static func visibleShape(_ project: Project, body: UUID) throws -> Shape {
        let evaluated = try evaluate(project, anew: true)
        guard evaluated.visible.contains(body), let shape = evaluated.shapes[body] else {
            throw CADFailure.message("Selecciona un cuerpo visible.")
        }
        return shape
    }

    static func drawing(_ project: Project, body: UUID, sectionY: Double?) throws -> TechnicalDrawing {
        let shape = try visibleShape(project, body: body)
        var bounds = FXMeasure(), error = FXError()
        guard fx_measure(shape.pointer, &bounds, &error) != 0 else { throw failure(&error) }
        var views = [[FXLine]](), circles = [[FXCircle]]()
        for view in 0..<(sectionY == nil ? 3 : 4) {
            var drawing = FXDrawing()
            guard fx_drawing(shape.pointer, Int32(view), sectionY ?? 0, &drawing, &error) != 0 else {
                throw failure(&error)
            }
            defer { fx_free_drawing(&drawing) }
            circles.append(Array(UnsafeBufferPointer(start:drawing.circles,count:drawing.circleCount)))
            views.append(Array(UnsafeBufferPointer(start: drawing.lines, count: drawing.count)))
        }
        return TechnicalDrawing(views: views, circles: circles, bounds: bounds, sectionY: sectionY)
    }

    static func export(_ project: Project, body: UUID, stl: Bool, deflection: Double) throws -> Data {
        let shape = try visibleShape(project, body: body)
        return try withTemporary { folder in
            let file = folder.appendingPathComponent(stl ? "body.stl" : "body.step")
            var error = FXError()
            guard fx_export(shape.pointer, file.path, stl ? 1 : 0, deflection, &error) != 0 else {
                throw failure(&error)
            }
            return try read(file)
        }
    }
}
