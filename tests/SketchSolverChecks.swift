import Foundation
import simd

// Acceptance checks of the sketch solver (README-FASE-28.md, delivery 28-E1), written against the contract only.
// Degrees of freedom: 2 per vertex and 3 per circle, minus the independent equations of each constraint.

private typealias P = SIMD2<Double>
private typealias Kind = SketchConstraint.Kind

private func rule(_ kind: Kind, _ refs: [UUID], _ value: Double? = nil) -> SketchConstraint {
    SketchConstraint(kind: kind, refs: refs, value: value)
}

private func sketch(_ points: [P], circles: [SIMD3<Double>] = []) -> PolygonSketch {
    var result = PolygonSketch(vertices: points.map { SketchVertex(position: $0) })
    result.openings = circles
    return result
}

private extension PolygonSketch {
    func v(_ i: Int) -> UUID { vertices[i].id! }
    func c(_ i: Int) -> UUID { openingIDs![i] }
    func p(_ i: Int) -> P { vertices[i].position }
    func pinned(_ list: [Int]) -> PolygonSketch {
        var result = self
        for i in list { result.vertices[i].fixed = true }
        return result
    }
    func with(_ list: [SketchConstraint]) -> PolygonSketch {
        var result = self
        result.constraints = (constraints ?? []) + list
        return result
    }
    func arcRadius(_ i: Int) -> Double { length(vector(i)) / (2 * sin(abs(vertices[i].arcDegrees!) * .pi / 360)) }
    func arcCenter(_ i: Int) -> P {
        let chord = vector(i)
        return p(i) + chord/2 + P(-chord.y,chord.x) / (2 * tan(vertices[i].arcDegrees! * .pi / 360))
    }
}

private func close(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a-b) <= tolerance }
private func close(_ a: P, _ b: P, _ tolerance: Double = 1e-6) -> Bool { length(a-b) <= tolerance }
private func cross2(_ a: P, _ b: P) -> Double { a.x*b.y - a.y*b.x }
private func turn(_ a: P, _ b: P) -> Double { atan2(cross2(a,b),dot(a,b)) * 180 / .pi } // Signed, counterclockwise.

/// Solves a copy, and checks that the diagnosis of the result is clean and has the expected freedom.
private func solved(_ name: String, _ input: PolygonSketch, freedom: Int?) -> PolygonSketch {
    var result = input
    do { try result.solveRelations() } catch { fatalError("\(name): \(error.localizedDescription)") }
    let found = result.diagnose()
    precondition(found.converged && found.incompatible.isEmpty, "\(name): \(found)")
    precondition(found.redundant.isEmpty, "\(name): redundancia inesperada \(found)")
    if let freedom { precondition(found.freedom == freedom, "\(name): se esperaban \(freedom) grados y hay \(String(describing: found.freedom))") }
    precondition(result.constraints == input.constraints, "\(name): el solucionador cambió las restricciones")
    return result
}

/// Solving must throw and leave the sketch exactly as it was.
private func rejected(_ name: String, _ input: PolygonSketch) {
    var result = input
    do {
        try result.solveRelations()
        fatalError("\(name): se aceptó")
    } catch {
        precondition(!error.localizedDescription.isEmpty, "\(name): error sin mensaje")
        precondition(result == input, "\(name): no conservó el último estado válido")
    }
}

/// Rejected, and the diagnosis names at least one of `blamed` and nothing that does not exist.
private func incompatible(_ name: String, _ input: PolygonSketch, _ blamed: [SketchConstraint]) {
    rejected(name,input)
    let found = input.diagnose()
    let named = Set(found.incompatible), all = Set((input.constraints ?? []).map(\.id))
    precondition(found.freedom == nil, "\(name): grados \(String(describing: found.freedom)) en reglas incompatibles")
    precondition(!named.isDisjoint(with: blamed.map(\.id)) && named.isSubset(of: all), "\(name): incompatible \(found.incompatible)")
}

private func checkAcceptanceTable() {
    // The counts must not depend on the size or the distance to the origin.
    for scale in [0.01, 1, 100] {
        for origin in [P.zero, P(5000,-3000)] {
            let tag = "tabla x\(scale) en \(origin)"
            // 4 vertices: 8. H and V remove 1 each: 4. A fixed corner removes 2: 2. Width and height: 0.
            let free = sketch([[0,0],[20,1],[21,11],[-1,10]].map { origin + $0*scale })
            _ = solved("\(tag), libre",free,freedom: 8)
            let axes = free.with([rule(.horizontal,[free.v(0),free.v(1)]), rule(.vertical,[free.v(1),free.v(2)]),
                                  rule(.horizontal,[free.v(2),free.v(3)]), rule(.vertical,[free.v(3),free.v(0)])])
            let square = solved("\(tag), ejes",axes,freedom: 4)
            precondition(close(square.p(0).y,square.p(1).y) && close(square.p(2).y,square.p(3).y), "\(tag): horizontales")
            precondition(close(square.p(1).x,square.p(2).x) && close(square.p(3).x,square.p(0).x), "\(tag): verticales")
            let cornered = solved("\(tag), esquina",square.with([rule(.fixed,[square.v(0)])]),freedom: 2)
            precondition(close(cornered.p(0),square.p(0)), "\(tag): se movió la esquina fija")
            let sized = cornered.with([rule(.distance,[free.v(0),free.v(1)],20*scale),
                                       rule(.distance,[free.v(1),free.v(2)],10*scale)])
            let done = solved("\(tag), cotas",sized,freedom: 0)
            precondition(close(length(done.vector(0)),20*scale) && close(length(done.vector(1)),10*scale)
                         && close(length(done.vector(2)),20*scale), "\(tag): medidas")
            precondition(close(done.p(0),square.p(0)), "\(tag): se movió la esquina al acotar")

            // The opposite width follows from the others: still 0 degrees, with a warning.
            let extra = rule(.distance,[free.v(2),free.v(3)],20*scale)
            var over = done.with([extra])
            do { try over.solveRelations() } catch { fatalError("\(tag): redundante rechazada, \(error)") }
            let found = over.diagnose()
            precondition(found.freedom == 0 && found.converged && found.incompatible.isEmpty, "\(tag): redundante \(found)")
            precondition(found.redundant.contains(extra.id), "\(tag): falta el aviso de redundancia")
            precondition(Set(found.redundant).isSubset(of: Set(over.constraints!.map(\.id))), "\(tag): UUID ajeno")

            let clash = rule(.distance,[free.v(2),free.v(3)],25*scale)
            incompatible("\(tag), contradictoria",done.with([clash]),[clash])
        }
    }

    // A circle is center and radius: 3. Fixed: 0. Concentric removes 2 of 6: 4.
    let one = sketch([],circles: [[3,4,5]])
    _ = solved("círculo libre",one,freedom: 3)
    let still = solved("círculo fijado",one.with([rule(.fixed,[one.c(0)])]),freedom: 0)
    precondition(still.openings == one.openings, "círculo fijado: se movió")
    let two = sketch([],circles: [[0,0,5],[1,2,8]])
    let shared = solved("concéntricos",two.with([rule(.concentric,[two.c(0),two.c(1)])]),freedom: 4)
    precondition(close(shared.openings[0].x,shared.openings[1].x) && close(shared.openings[0].y,shared.openings[1].y), "concéntricos")
    precondition(close(shared.openings[0].z,5) && close(shared.openings[1].z,8), "concéntricos: cambiaron los radios")
    // Profile and hole together: 8 + 3.
    _ = solved("rectángulo y círculo",sketch([[0,0],[20,0],[20,10],[0,10]],circles: [[5,5,2]]),freedom: 11)
}

private func checkEveryKind() {
    // A general quadrilateral has 8. Sides 0 and 2 share no vertex.
    let q = sketch([[0,0],[20,1],[18,12],[1,9]])
    let pinned = q.pinned([0,1,2,3])
    let sides = (q.v(0),q.v(2))
    func valid(_ name: String, _ c: SketchConstraint, on base: PolygonSketch = q, freedom: Int,
               _ holds: (PolygonSketch) -> Bool) {
        let result = solved(name,base.with([c]),freedom: freedom)
        precondition(holds(result), "\(name): la geometría no cumple, \(result.vertices.map(\.position)) \(result.openings)")
        do { try result.validate() } catch { if !result.vertices.isEmpty { fatalError("\(name): \(error)") } }
    }
    // Invalid: every referenced point is pinned by its flag, which has no UUID, so only the constraint can be named.
    func invalid(_ name: String, _ c: SketchConstraint, on base: PolygonSketch = pinned) {
        incompatible("\(name) imposible",base.with([c]),[c])
    }

    let coincident = rule(.coincident,[q.v(0),q.v(2)])  // 2 equations.
    valid("coincident",coincident,freedom: 6) { close($0.p(0),$0.p(2)) }
    invalid("coincident",coincident)
    let horizontal = rule(.horizontal,[q.v(0),q.v(1)])
    valid("horizontal",horizontal,freedom: 7) { close($0.p(0).y,$0.p(1).y) && length($0.vector(0)) > 1 }
    invalid("horizontal",horizontal)
    let vertical = rule(.vertical,[q.v(1),q.v(2)])
    valid("vertical",vertical,freedom: 7) { close($0.p(1).x,$0.p(2).x) && length($0.vector(1)) > 1 }
    invalid("vertical",vertical)
    let parallel = rule(.parallel,[sides.0,sides.1])
    valid("parallel",parallel,freedom: 7) {
        length($0.vector(0)) > 1 && length($0.vector(2)) > 1 && close(cross2(normalize($0.vector(0)),normalize($0.vector(2))),0)
    }
    invalid("parallel",parallel)
    let perpendicular = rule(.perpendicular,[q.v(0),q.v(1)])
    valid("perpendicular",perpendicular,freedom: 7) {
        length($0.vector(0)) > 1 && length($0.vector(1)) > 1 && close(dot(normalize($0.vector(0)),normalize($0.vector(1))),0)
    }
    invalid("perpendicular",perpendicular)

    // Straight sides that are tangent at their joint go on in the same direction: 1 equation.
    let bent = sketch([[0,0],[20,0],[30,4],[0,15]])
    let tangent = rule(.tangent,[bent.v(0),bent.v(1)])
    valid("tangent recta-recta",tangent,on: bent,freedom: 7) { close(turn($0.vector(0),$0.vector(1)),0,1e-5) }
    invalid("tangent recta-recta",tangent,on: bent.pinned([0,1,2]))
    // A line followed by an arc: the chord of the arc turns half its sweep.
    var rounded = sketch([[0,0],[20,0],[28,6],[0,15]])
    rounded.vertices[1].arcDegrees = 90
    let smooth = rule(.tangent,[rounded.v(0),rounded.v(1)])
    let joined = solved("tangent recta-arco",rounded.with([smooth]),freedom: nil)
    precondition(close(turn(joined.vector(0),joined.vector(1)),joined.vertices[1].arcDegrees!/2,1e-5), "tangent recta-arco")
    // A line and a circle: the distance from the center to the line is the radius. 8 + 3 - 1.
    let near = sketch([[0,0],[20,0],[20,20],[0,20]],circles: [[10,6,4]])
    let touch = rule(.tangent,[near.v(0),near.c(0)])
    valid("tangent recta-círculo",touch,on: near,freedom: 10) {
        close(abs(cross2(normalize($0.vector(0)),P($0.openings[0].x,$0.openings[0].y)-$0.p(0))),$0.openings[0].z,1e-5)
    }
    let held = near.pinned([0,1])
    let frozen = rule(.fixed,[held.c(0)])
    incompatible("tangent recta-círculo imposible",held.with([frozen,touch]),[frozen,touch])

    let equal = rule(.equal,[sides.0,sides.1])
    valid("equal segmentos",equal,freedom: 7) { close(length($0.vector(0)),length($0.vector(2))) }
    invalid("equal segmentos",equal)
    let circles = sketch([],circles: [[0,0,5],[20,0,8]])
    let same = rule(.equal,[circles.c(0),circles.c(1)])      // 6 - 1.
    valid("equal círculos",same,on: circles,freedom: 5) { close($0.openings[0].z,$0.openings[1].z) }
    let sizes = [rule(.radius,[circles.c(0)],5), rule(.radius,[circles.c(1)],8)]
    incompatible("equal círculos imposible",circles.with(sizes+[same]),sizes+[same])

    let concentric = rule(.concentric,[circles.c(0),circles.c(1)]) // 6 - 2.
    valid("concentric",concentric,on: circles,freedom: 4) {
        close($0.openings[0].x,$0.openings[1].x) && close($0.openings[0].y,$0.openings[1].y)
    }
    let centers = [rule(.fixed,[circles.c(0)]), rule(.fixed,[circles.c(1)])]
    incompatible("concentric imposible",circles.with(centers+[concentric]),centers+[concentric])
    var arched = sketch([[0,0],[20,0],[20,20],[0,20]],circles: [[5,5,2]])
    arched.vertices[1].arcDegrees = 90
    let around = solved("concentric arco",arched.with([rule(.concentric,[arched.v(1),arched.c(0)])]),freedom: nil)
    precondition(close(around.arcCenter(1),P(around.openings[0].x,around.openings[0].y),1e-5), "concentric arco")

    // Midpoint on the axis and joining line across it: 2 equations.
    let mirror = rule(.symmetric,[q.v(0),q.v(1),q.v(2)])
    valid("symmetric",mirror,freedom: 6) {
        let axis = normalize($0.vector(2))
        return length($0.vector(2)) > 1 && close(dot($0.p(1)-$0.p(0),axis),0)
            && close(cross2(axis,($0.p(0)+$0.p(1))/2-$0.p(2)),0)
    }
    invalid("symmetric",mirror)

    let distance = rule(.distance,[q.v(0),q.v(2)],30)
    valid("distance",distance,freedom: 7) { close(length($0.p(2)-$0.p(0)),30) }
    invalid("distance",distance)
    let toCenter = rule(.distance,[near.v(0),near.c(0)],9)
    valid("distance a un centro",toCenter,on: near,freedom: 10) {
        close(length(P($0.openings[0].x,$0.openings[0].y)-$0.p(0)),9)
    }
    for degrees in [45.0, -60] {
        let start = sketch([[0,0],[20,0],[30,degrees > 0 ? 6 : -6],[0,15]])
        let angle = rule(.angle,[start.v(0),start.v(1)],degrees)
        valid("angle \(degrees)",angle,on: start,freedom: 7) {
            length($0.vector(0)) > 1 && length($0.vector(1)) > 1 && close(turn($0.vector(0),$0.vector(1)),degrees,1e-5)
        }
        invalid("angle \(degrees)",angle,on: start.pinned([0,1,2]))
    }

    let single = sketch([],circles: [[2,3,5]])
    for (kind,value,radius) in [(Kind.radius,7.0,7.0), (.diameter,18,9)] { // 3 - 1.
        let size = rule(kind,[single.c(0)],value)
        valid(kind.rawValue,size,on: single,freedom: 2) { close($0.openings[0].z,radius) }
        let lock = rule(.fixed,[single.c(0)])
        incompatible("\(kind.rawValue) imposible",single.with([lock,size]),[lock,size])
        var arc = sketch([[0,0],[20,0],[20,20],[0,20]])
        arc.vertices[1].arcDegrees = 90
        let shaped = solved("\(kind.rawValue) de arco",arc.with([rule(kind,[arc.v(1)],value*3)]),freedom: nil)
        precondition(close(shaped.arcRadius(1),radius*3,1e-5), "\(kind.rawValue) de arco: \(shaped.arcRadius(1))")
    }

    let fixed = rule(.fixed,[q.v(0)])
    valid("fixed",fixed,freedom: 6) { close($0.p(0),q.p(0)) }
    let ends = [fixed, rule(.fixed,[q.v(1)])], apart = rule(.distance,[q.v(0),q.v(1)],40)
    incompatible("fixed imposible",q.with(ends+[apart]),ends+[apart])

    // Length and direction stay, the side may still slide: 2 equations.
    let rigid = rule(.rigid,[q.v(0)])
    valid("rigid",rigid,freedom: 6) { close($0.vector(0),q.vector(0)) }
    let stretched = rule(.distance,[q.v(0),q.v(1)],40)
    incompatible("rigid imposible",q.with([rigid,stretched]),[rigid,stretched])
}

private func checkLimitsAndReferences() {
    let base = sketch([[0,0],[20,0],[20,10],[0,10]],circles: [[5,5,2]])
    let a = base.v(0), b = base.v(1), circle = base.c(0), missing = UUID()

    // Every kind with references that do not exist, and with too few or too many.
    for kind in Kind.allCases {
        let value: Double? = [.distance,.angle,.radius,.diameter].contains(kind) ? 10 : nil
        for count in [0,1,2,3] {
            rejected("\(kind) con \(count) referencias inexistentes",
                     base.with([rule(kind,(0..<count).map { _ in UUID() },value)]))
        }
    }
    let wrong: [(String, SketchConstraint)] = [
        ("una referencia perdida", rule(.horizontal,[a,missing])),
        ("eje perdido", rule(.symmetric,[a,b,missing])),
        ("aridad corta", rule(.coincident,[a])), ("aridad larga", rule(.coincident,[a,b,base.v(2)])),
        ("simetría sin eje", rule(.symmetric,[a,b])), ("radio de dos", rule(.radius,[circle,circle],3)),
        ("radio de un lado recto", rule(.radius,[a],3)), ("concéntrico de un lado recto", rule(.concentric,[a,circle])),
        ("igualar lado y círculo", rule(.equal,[a,circle])), ("paralelo a un círculo", rule(.parallel,[a,circle])),
        ("distancia sin valor", rule(.distance,[a,b])), ("ángulo sin valor", rule(.angle,[a,b])),
        ("radio sin valor", rule(.radius,[circle])), ("diámetro sin valor", rule(.diameter,[circle])),
        ("distancia negativa", rule(.distance,[a,b],-5)), ("distancia no numérica", rule(.distance,[a,b],.nan)),
        ("distancia infinita", rule(.distance,[a,b],.infinity)), ("distancia enorme", rule(.distance,[a,b],1e9)),
        ("radio nulo", rule(.radius,[circle],0)), ("radio negativo", rule(.radius,[circle],-2)),
        ("radio enorme", rule(.radius,[circle],10_001)), ("diámetro nulo", rule(.diameter,[circle],0)),
        ("ángulo de 181", rule(.angle,[a,b],181)), ("ángulo de -181", rule(.angle,[a,b],-181)),
        ("ángulo no numérico", rule(.angle,[a,b],.nan))
    ]
    for (name,c) in wrong { rejected(name,base.with([c])) }

    // Both ends of the angle range are accepted.
    for degrees in [180.0,-180] {
        let turned = solved("ángulo \(degrees)",base.with([rule(.angle,[a,b],degrees)]),freedom: 10)
        precondition(close(abs(turn(turned.vector(0),turned.vector(1))),180,1e-4), "ángulo \(degrees)")
    }

    // A later impossible edit keeps the last state that was solved.
    let width = rule(.distance,[a,b],25)
    let good = solved("antes del cambio",base.pinned([0]).with([width]),freedom: nil)
    let clash = rule(.distance,[a,b],30)
    incompatible("cambio imposible",good.with([clash]),[width,clash])
    var edited = good
    edited.constraints![0].value = 35
    let again = solved("cota editada",edited,freedom: nil)
    precondition(close(length(again.vector(0)),35) && close(again.p(0),good.p(0)), "cota editada")

    // The same rule twice is redundant, not incompatible.
    let level = rule(.horizontal,[a,b]), twice = rule(.horizontal,[a,b])
    let found = base.with([level,twice]).diagnose()
    precondition(found.freedom == 10 && found.incompatible.isEmpty && found.redundant.contains(twice.id), "duplicada: \(found)")

    // Constraints survive the document.
    do {
        let restored = try JSONDecoder().decode(PolygonSketch.self,from: JSONEncoder().encode(again))
        precondition(restored == again && restored.constraints == again.constraints && restored.diagnose() == again.diagnose(),
                     "guardar y reabrir")
    } catch { fatalError("guardar y reabrir: \(error)") }
}

private func checkDragging() {
    // Moves and then solves, as the editor does.
    func drag(_ name: String, _ start: PolygonSketch, _ i: Int, to target: P) -> PolygonSketch {
        var result = start
        do {
            try result.move(i,to: target)
            try result.solveRelations()
        } catch { fatalError("\(name): \(error.localizedDescription)") }
        precondition(result.diagnose().incompatible.isEmpty && result.constraints == start.constraints, name)
        return result
    }
    let q = sketch([[0,0],[20,0],[20,10],[0,10]])
    let box = q.with([rule(.horizontal,[q.v(0),q.v(1)]), rule(.vertical,[q.v(1),q.v(2)]),
                      rule(.horizontal,[q.v(2),q.v(3)]), rule(.vertical,[q.v(3),q.v(0)]),
                      rule(.distance,[q.v(0),q.v(1)],20)])
    func holds(_ s: PolygonSketch) -> Bool {
        close(s.p(0).y,s.p(1).y) && close(s.p(2).y,s.p(3).y) && close(s.p(1).x,s.p(2).x)
            && close(s.p(3).x,s.p(0).x) && close(length(s.vector(0)),20)
    }
    // Free to translate, so the target is reachable.
    let free = drag("arrastre libre",box,2,to: [30,15])
    precondition(holds(free) && close(free.p(2),[30,15],1e-3), "arrastre libre: \(free.p(2))")
    // With P1 pinned the width rules: only the height follows.
    let anchored = drag("arrastre anclado",box.pinned([0]),2,to: [30,15])
    precondition(holds(anchored) && anchored.p(0) == .zero && close(anchored.p(2),[20,15],1e-3), "arrastre anclado: \(anchored.p(2))")

    // A point on a circle of radius 10 goes to the closest place to the cursor.
    let line = sketch([[0,0],[10,0],[10,10]]).pinned([0])
    let rod = line.with([rule(.distance,[line.v(0),line.v(1)],10)])
    var swung = rod
    for target in [P(0,50), P(-30,40), P(100,0)] {
        swung = drag("arrastre con cota a \(target)",swung,1,to: target)
        precondition(close(swung.p(1),normalize(target)*10,1e-3), "arrastre con cota: \(swung.p(1))")
    }

    // A fully determined profile and a fixed point do not move, whether move throws or not.
    let tall = box.pinned([0]).with([rule(.distance,[q.v(1),q.v(2)],10)])
    let locked = q.with([rule(.fixed,[q.v(0)])])
    for (name,start,i) in [("definido",tall,2), ("punto fijo",locked,0)] {
        var result = start
        do {
            try result.move(i,to: [50,60])
            try result.solveRelations()
        } catch {}
        for j in result.vertices.indices { precondition(close(result.p(j),start.p(j)), "arrastre de \(name): se movió P\(j+1)") }
    }
}

private func checkMigration() {
    func keeps(_ name: String, _ old: PolygonSketch, freedom: Int?) {
        var result = old
        do {
            try result.solveRelations()
            try result.validate()
        } catch { fatalError("\(name): \(error.localizedDescription)") }
        precondition(result.constraints == old.constraints && result.openings == old.openings
                     && result.vertices.count == old.vertices.count, "\(name): reescribió el documento")
        for i in old.vertices.indices {
            var a = result.vertices[i], b = old.vertices[i]
            precondition(close(a.position,b.position,1e-9), "\(name): movió P\(i+1)")
            a.position = .zero
            b.position = .zero
            precondition(a == b, "\(name): cambió las reglas de P\(i+1)")
        }
        let found = result.diagnose()
        precondition(found.converged && found.incompatible.isEmpty, "\(name): \(found)")
        if let freedom { precondition(found.freedom == freedom, "\(name): \(found)") }
    }
    // Written as version 11 wrote it: rules, locked length and fixed point, without ids or constraints.
    let legacy = #"{"plane":0,"vertices":[{"position":[0,0],"rule":"Horizontal","fixed":true,"lockedLength":20},{"position":[20,0],"rule":"Vertical"},{"position":[20,10],"rule":"Horizontal"},{"position":[0,10],"rule":"Vertical"}]}"#
    do {
        var old = try JSONDecoder().decode(PolygonSketch.self,from: Data(legacy.utf8))
        old.identify(in: UUID())
        precondition(old.constraints == nil, "migración: aparecieron restricciones")
        // 8 - 4 axis rules - 2 fixed - 1 length.
        keeps("migración de rectángulo",old,freedom: 1)
        // A new constraint coexists with the implicit ones, and only it can be named.
        let clash = rule(.distance,[old.v(0),old.v(1)],30)
        incompatible("cota contra longitud antigua",old.with([clash]),[clash])
        let height = solved("cota sobre documento antiguo",old.with([rule(.distance,[old.v(1),old.v(2)],10)]),freedom: 0)
        for i in 0..<4 { precondition(close(height.p(i),old.p(i),1e-9), "cota sobre documento antiguo: movió P\(i+1)") }
    } catch { fatalError("migración: \(error)") }

    keeps("migración de ranura",.slot,freedom: nil)
    for segmentRule in [SegmentRule.rigid,.parallel,.perpendicular,.equal,.tangent] {
        var old = PolygonSketch.regular(4)
        do {
            try old.setSegment(1,rule: segmentRule,length: length(old.vector(1)))
            try old.solveRelations()
        } catch { fatalError("migración \(segmentRule): \(error)") }
        keeps("migración \(segmentRule)",old,freedom: nil)
    }
}

private func checkSolverPerformance() {
    let clock = ContinuousClock()
    for count in [32,64,128] {
        var profile = PolygonSketch.regular(count,radius: 100)
        let side = length(profile.vector(0))
        profile.constraints = (0..<count).map { rule(.distance,[profile.v($0),profile.v(profile.next($0))],side) }
        // Independent side lengths: 2n - n.
        var result = SketchDiagnosis()
        let diagnosis = clock.measure { result = profile.diagnose() }
        precondition(result.freedom == count && result.converged && result.redundant.isEmpty, "\(count) vértices: \(result)")

        var edited = profile
        edited.constraints![0].value = side * 1.05
        let solve = clock.measure { do { try edited.solveRelations() } catch { fatalError("\(count) vértices: \(error)") } }
        var moved = profile
        let drag = clock.measure {
            do {
                try moved.move(0,to: profile.p(0) + [1,1])
                try moved.solveRelations()
            } catch { fatalError("\(count) vértices, arrastre: \(error)") }
        }
        for i in 0..<count {
            precondition(close(length(edited.vector(i)),i == 0 ? side*1.05 : side), "\(count) vértices: lado \(i+1)")
            precondition(close(length(moved.vector(i)),side), "\(count) vértices, arrastre: lado \(i+1)")
        }
        let clash = profile.with([rule(.distance,[profile.v(0),profile.v(1)],side*2)])
        var stuck = clash
        let rejection = clock.measure { try? stuck.solveRelations() }
        precondition(stuck == clash, "\(count) vértices: el rechazo cambió el boceto")
        print("Solver \(count) vertices: diagnose \(diagnosis), solve \(solve), drag \(drag), rejection \(rejection).")
    }
}

func checkSketchSolver() {
    checkAcceptanceTable()
    checkEveryKind()
    checkLimitsAndReferences()
    checkDragging()
    checkMigration()
    checkSolverPerformance()
    print("Sketch solver acceptance checks passed.")
}
