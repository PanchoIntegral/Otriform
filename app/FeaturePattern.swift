import Foundation
import OtriformEngine
import simd

/// How a hole, a relief or a rib is repeated. The total counts the original.
struct Distribution: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case linear, circular, curve, mirror
        var title: String {
            switch self {
            case .linear: "Lineal"
            case .circular: "Circular"
            case .curve: "Sobre curva"
            case .mirror: "Simetría"
            }
        }
    }
    var kind = Kind.linear
    var count = 3
    /// Direction of a line, axis of a circle or normal of the mirror plane.
    var axis = RotationAxis.x
    var spacing = 20.0
    var angle = 360.0
    var center = [0.0, 0.0, 0.0]
    var offset = 0.0
    var path: UUID?
    var follow: Bool?
    var reversed: Bool?

    var total: Int { kind == .mirror ? 2 : count }

    /// The motion of each instance from the original, as the three rows of a 3 x 4 matrix.
    func motions(curve: Operation?) throws -> [[Double]] {
        guard (2...128).contains(total) else { throw CADFailure.message("Usa entre 2 y 128 instancias.") }
        let a = Int(axis.index)
        func matrix(_ turn: simd_double3x3 = matrix_identity_double3x3, _ shift: SIMD3<Double> = .zero) -> [Double] {
            (0..<3).flatMap { row in [turn[0][row], turn[1][row], turn[2][row], shift[row]] }
        }
        var unit = SIMD3<Double>.zero
        unit[a] = 1
        switch kind {
        case .linear:
            guard abs(spacing) >= 0.001, abs(spacing) <= 10000 else { throw CADFailure.message("Usa un paso entre 0.001 y 10000 mm.") }
            return (0..<total).map { matrix(matrix_identity_double3x3, unit * spacing * Double($0)) }
        case .circular:
            guard abs(angle) >= 0.001, abs(angle) <= 360, center.count == 3, center.allSatisfy({ abs($0) <= 10000 }) else {
                throw CADFailure.message("Usa un ángulo total de hasta 360° y un centro válido.")
            }
            // A full turn does not repeat the original at its end.
            let step = angle * .pi / 180 / Double(abs(angle) > 359.999 ? total : total - 1)
            let pivot = SIMD3(center[0], center[1], center[2])
            return (0..<total).map { i in
                let turn = simd_double3x3(simd_quatd(angle: step * Double(i), axis: unit))
                return matrix(turn, pivot - turn * pivot)
            }
        case .mirror:
            guard abs(offset) <= 10000 else { throw CADFailure.message("Plano de simetría fuera de rango.") }
            var turn = matrix_identity_double3x3
            turn[a][a] = -1
            return [matrix(), matrix(turn, unit * 2 * offset)]
        case .curve:
            var values = [Double](repeating: 0, count: total * 12)
            var error = FXError()
            let backwards: Int32 = reversed == true ? 1 : 0, turning: Int32 = follow == true ? 1 : 0, number = Int32(total)
            let done: Int32
            switch curve {
            case .path3D(let path):
                done = path.withEnginePath { fx_path3_motions($0, number, backwards, turning, &values, &error) }
            case .polygon(let profile) where profile.support == nil && (profile.isPath || profile.loops.count == 1):
                let points = profile.isPath ? profile.points : profile.loops[0].points
                let splines = profile.isPath ? profile.pathSplines : profile.loops[0].splines
                done = PolygonSketch.withEngineLoops([points], [splines]) {
                    fx_path_motions(profile.plane.rawValue, $0, profile.isPath ? 0 : 1, number, backwards, turning, &values, &error)
                }
            default:
                throw CADFailure.message("Elige una trayectoria o un perfil de un solo contorno en un plano principal.")
            }
            guard done != 0 else { throw Kernel.failure(&error) }
            return (0..<total).map { Array(values[$0 * 12..<$0 * 12 + 12]) }
        }
    }
}

extension Operation {
    /// Steps whose tool can be built again somewhere else.
    var repeatable: Bool {
        switch self {
        case .hole, .relief: true
        case .detail(_, let detail, _): detail.kind == .rib
        default: false
        }
    }
}
