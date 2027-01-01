import Foundation

struct Measure {
    enum Unit: String { case scalar = "", length = "mm", angle = "°" }
    var value: Double
    var unit: Unit = .scalar

    func checked() throws -> Measure {
        guard value.isFinite else { throw CADFailure.message("El resultado no es finito.") }
        return self
    }
}

struct Variables {
    private(set) var values: [String: Measure] = [:]

    init(_ source: String?) throws {
        guard let source else { return }
        guard source.utf8.count <= 16384 else { throw CADFailure.message("Máximo 16 KiB de variables.") }
        var pending: [(String, String)] = []
        var names = Set<String>()
        for line in source.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            let parts = line.components(separatedBy: "=")
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            guard parts.count == 2, name.first?.isLetter == true, name.count <= 48,
                  name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
                  !["mm", "deg", "grados", "pi"].contains(name) else {
                throw CADFailure.message("Usa nombre = expresión en cada línea. Revisa «\(name)».")
            }
            guard names.insert(name).inserted else { throw CADFailure.message("Nombre repetido: \(name).") }
            guard names.count <= 128 else { throw CADFailure.message("Máximo 128 variables.") }
            pending.append((name, parts[1]))
        }
        // Resolve forward references without recursing through the variable graph.
        while !pending.isEmpty {
            var waiting: [(String, String)] = []
            for (name, expression) in pending {
                do { values[name] = try Formula.evaluate(expression, values) }
                catch let missing as Formula.Missing where names.contains(missing.name) { waiting.append((name, expression)) }
                catch { throw CADFailure.message("\(name) · \(error.localizedDescription)") }
            }
            guard waiting.count < pending.count else {
                throw CADFailure.message("Dependencia circular entre variables: " + waiting.map { $0.0 }.joined(separator: ", "))
            }
            pending = waiting
        }
    }
}

private struct Formula {
    struct Missing: LocalizedError {
        let name: String
        var errorDescription: String? { "Variable desconocida: \(name)." }
    }

    private var text: ArraySlice<Character>
    private let values: [String: Measure]
    private static let incompatible = CADFailure.message("Unidades incompatibles.")

    static func evaluate(_ source: String, _ values: [String: Measure]) throws -> Measure {
        guard source.utf8.count <= 512 else { throw CADFailure.message("La fórmula supera 512 bytes.") }
        var parser = Formula(text: ArraySlice(source), values: values)
        let result = try parser.expression(0)
        guard parser.next == nil else { throw CADFailure.message("Revisa el final de la fórmula.") }
        return result
    }

    private var next: Character? {
        mutating get {
            while text.first?.isWhitespace == true { text.removeFirst() }
            return text.first
        }
    }

    private mutating func take(_ options: String) -> Bool {
        guard let c = next, options.contains(c) else { return false }
        text.removeFirst()
        return true
    }

    private mutating func expression(_ depth: Int) throws -> Measure {
        guard depth <= 24 else { throw CADFailure.message("Demasiados paréntesis anidados.") }
        var lhs = try product(depth)
        while let op = next, take("+-−") {
            let rhs = try product(depth)
            guard lhs.unit == rhs.unit else { throw Self.incompatible }
            lhs.value += op == "+" ? rhs.value : -rhs.value
            lhs = try lhs.checked()
        }
        return lhs
    }

    private mutating func product(_ depth: Int) throws -> Measure {
        var lhs = try factor(depth)
        while let op = next, take("*/×÷") {
            let rhs = try factor(depth)
            if op == "*" || op == "×" {
                guard lhs.unit == .scalar || rhs.unit == .scalar else { throw Self.incompatible }
                if lhs.unit == .scalar { lhs.unit = rhs.unit }
                lhs.value *= rhs.value
            } else {
                guard rhs.value != 0 else { throw CADFailure.message("División por cero.") }
                guard rhs.unit == .scalar || lhs.unit == rhs.unit else { throw Self.incompatible }
                if lhs.unit == rhs.unit { lhs.unit = .scalar }
                lhs.value /= rhs.value
            }
            lhs = try lhs.checked()
        }
        return lhs
    }

    private mutating func factor(_ depth: Int) throws -> Measure {
        var sign = 1.0
        while let op = next, take("+-−") { if op != "+" { sign = -sign } }
        var result: Measure
        if take("(") {
            result = try expression(depth + 1)
            guard take(")") else { throw CADFailure.message("Falta cerrar un paréntesis.") }
        } else if next?.isLetter == true {
            let name = String(text.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            text.removeFirst(name.count)
            if take("(") {
                let arg = try expression(depth + 1)
                guard take(")") else { throw CADFailure.message("Revisa el argumento de \(name).") }
                switch name {
                case "abs": result = Measure(value: abs(arg.value), unit: arg.unit)
                case "sqrt":
                    guard arg.unit == .scalar else { throw Self.incompatible }
                    result = Measure(value: sqrt(arg.value))
                case "sin", "cos", "tan":
                    guard arg.unit != .length else { throw Self.incompatible }
                    let radians = arg.value * .pi / 180
                    result = Measure(value: name == "sin" ? sin(radians) : name == "cos" ? cos(radians) : tan(radians))
                default: throw CADFailure.message("Función desconocida: \(name).")
                }
            } else if name == "pi" { result = Measure(value: .pi) }
            else if let known = values[name] { result = known }
            else { throw Missing(name: name) }
        } else {
            let number = text.prefix { $0.isNumber || $0 == "." || $0 == "," }
            var literal = String(number)
            text.removeFirst(number.count)
            if text.first == "e" || text.first == "E" {
                literal.append(text.removeFirst())
                if text.first == "+" || text.first == "-" { literal.append(text.removeFirst()) }
                while text.first?.isNumber == true { literal.append(text.removeFirst()) }
            }
            guard let value = Double(literal.replacingOccurrences(of: ",", with: ".")) else {
                throw CADFailure.message("Se esperaba un número, variable o función.")
            }
            result = Measure(value: value)
        }
        if let first = next, first == "°" || first.isLetter {
            let suffix = first == "°" ? "°" : String(text.prefix { $0.isLetter })
            guard result.unit == .scalar else { throw Self.incompatible }
            switch suffix {
            case "mm": result.unit = .length
            case "°", "deg", "grados": result.unit = .angle
            default: throw CADFailure.message("Unidad desconocida: \(suffix).")
            }
            text.removeFirst(suffix.count)
        }
        result.value *= sign
        return try result.checked()
    }
}

extension Project {
    mutating func resolveFormulas() throws {
        let variables = try Variables(variables)
        for i in features.indices {
            guard let formulas = features[i].formulas else { continue }
            do { features[i].operation = try features[i].operation.resolving(formulas, in: variables) }
            catch { throw CADFailure.message("\(features[i].title) · \(error.localizedDescription)") }
        }
    }
}

extension Operation {
    // Keys are part of the document format and independent of the inspector's translated labels.
    func resolving(_ formulas: [String: String], in variables: Variables) throws -> Operation {
        // A sketch has one formula per dimension, and there can be many.
        let limit = if case .polygon = self { PolygonSketch.maxConstraints } else { 16 }
        guard formulas.count <= limit else { throw CADFailure.message("Demasiadas fórmulas en un paso.") }
        var remaining = formulas
        func field(_ key: String, _ original: Double, _ unit: Measure.Unit = .length) throws -> Double {
            guard let source = remaining.removeValue(forKey: key) else { return original }
            let result = try Formula.evaluate(source, variables.values)
            guard result.unit == .scalar || result.unit == unit else {
                throw CADFailure.message("Unidad incompatible. Se esperaba \(unit.rawValue).")
            }
            return result.value
        }
        func placement(_ p: Placement) throws -> Placement {
            var next = p
            next.x = try field("x", p.x)
            next.y = try field("y", p.y)
            next.z = try field("z", p.z)
            next.degrees = try field("angle", p.degrees, .angle)
            return next
        }
        let result: Operation
        switch self {
        case .box(let x, let y, let z):
            result = try .box(field("width", x), field("length", y), field("height", z))
        case .cylinder(let r, let h): result = try .cylinder(field("radius", r), field("height", h))
        case .sketch(let plane, let circle, let u, let v, let w, let l):
            result = try .sketch(plane, circle, field("u", u), field("v", v), field(circle ? "radius" : "width", w),
                                 circle ? l : field("length", l))
        case .ellipse(let plane, let u, let v, let a, let b):
            result = try .ellipse(plane, field("u", u), field("v", v), field("a", a), field("b", b))
        case .extrude(let id, let h): result = try .extrude(id, field("height", h))
        case .twoSided(let id, let h, let back): result = try .twoSided(id, field("height", h), field("reverse", back))
        case .hole(let id, let plane, let u, let v, let d):
            result = try .hole(id, plane, field("u", u), field("v", v), field("diameter", d))
        case .detail(let id, var detail, let size):
            let first = try detail.kind == .draft ? field("angle", size, .angle) : field(detail.kind == .rib ? "thickness" : "size", size)
            if let other = detail.second { detail.second = try field(detail.kind == .rib ? "height" : "size2", other) }
            result = .detail(id, detail, first)
        case .featurePattern(let seed, var pattern):
            switch pattern.kind {
            case .linear: pattern.spacing = try field("distance", pattern.spacing)
            case .circular: pattern.angle = try field("angle", pattern.angle, .angle)
            case .mirror: pattern.offset = try field("offset", pattern.offset)
            case .curve: break
            }
            result = .featurePattern(seed: seed, distribution: pattern)
        case .mirror(let id, let plane, let d): result = try .mirror(id, plane, field("offset", d))
        case .press(let id, let face, let d, let ref): result = try .press(id, face, field("distance", d), ref)
        case .relief(let id, let d, let cut): result = try .relief(id, field("depth", d), cut)
        case .loft(let a, let b, let h): result = try .loft(a, b, field("distance", h))
        case .sweep(let id, let r): result = try .sweep(id, field("radius", r))
        case .revolve(let id, let a): result = try .revolve(id, field("angle", a, .angle))
        case .transmission(let a, let b, let angle): result = try .transmission(a, b, field("angle", angle, .angle))
        case .mate(let a, let b, let axis, let gap): result = try .mate(a, b, axis, field("gap", gap))
        case .hardware(let part, let size, let length): result = try .hardware(part, size, field("length", length))
        case .transform(let id, let p): result = try .transform(id, placement(p))
        case .pattern(let base, let tool, var pattern):
            pattern.step = try placement(pattern.step)
            result = .pattern(base, tool, pattern)
        case .gear(var gear):
            gear.module = try field("module", gear.module)
            gear.thickness = try field("thickness", gear.thickness)
            gear.bore = try field("bore", gear.bore)
            result = .gear(gear)
        case .bearing(var bearing):
            bearing.bore = try field("bore", bearing.bore)
            bearing.outer = try field("outer", bearing.outer)
            bearing.width = try field("width", bearing.width)
            bearing.ball = try field("ball", bearing.ball)
            result = .bearing(bearing)
        case .drill(let id, var drill):
            drill.u = try field("u", drill.u)
            drill.v = try field("v", drill.v)
            drill.diameter = try field("diameter", drill.diameter)
            if let outer = drill.countersink { drill.countersink = try field("outer", outer) }
            drill.pitchU = try field("pitchU", drill.pitchU)
            drill.pitchV = try field("pitchV", drill.pitchV)
            drill.radius = try field("radius", drill.radius)
            drill.angle = try field("angle", drill.angle, .angle)
            result = .drill(id, drill)
        case .joint(let fixed, let moving, var joint):
            let unit: Measure.Unit = joint.kind == .hinge ? .angle : .length
            joint.lower = try field("lower", joint.lower, unit)
            joint.upper = try field("upper", joint.upper, unit)
            joint.position = try field("position", joint.position, unit)
            joint.pivotOffset.x = try field("x", joint.pivotOffset.x)
            joint.pivotOffset.y = try field("y", joint.pivotOffset.y)
            joint.pivotOffset.z = try field("z", joint.pivotOffset.z)
            result = .joint(fixed, moving, joint)
        case .polygon(var sketch):
            var changed = false
            for i in (sketch.constraints ?? []).indices {
                let constraint = sketch.constraints![i]
                guard let old = constraint.value else { continue }
                let new = try field("c.\(constraint.id.uuidString)", old, constraint.kind == .angle ? .angle : .length)
                if new != old { (sketch.constraints![i].value, changed) = (new, true) }
            }
            // Only then: opening a document must not move its geometry.
            if changed {
                try sketch.checkConstraints()
                try sketch.solveRelations()
            }
            result = .polygon(sketch)
        default: result = self
        }
        guard remaining.isEmpty else { throw CADFailure.message("Una fórmula apunta a una medida inexistente.") }
        return result
    }
}
