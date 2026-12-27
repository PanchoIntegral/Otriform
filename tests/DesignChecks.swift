import Foundation

/// Runs operations as a model writes them and returns the solids the engine builds.
private func design(_ json: String, on base: Project = Project()) throws -> (project: Project, bodies: [Body]) {
    let project = try base.applying(JSONDecoder().decode([AgentOperation].self, from: Data(json.utf8)))
    let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
    return (project, try Kernel.bodies(saved))
}

private func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-3, line: UInt = #line) {
    precondition(abs(a - b) <= tolerance * max(1, abs(b)), "\(a) is not \(b)", line: line)
}

private func rejected(_ json: String, on base: Project = Project(), _ reason: String, line: UInt = #line) {
    do {
        _ = try design(json, on: base)
        fatalError("Accepted: \(json)", line: line)
    } catch { precondition(error.localizedDescription.contains(reason), error.localizedDescription, line: line) }
}

func checkDesign() throws {
    let pi = Double.pi
    func volume(_ json: String, line: UInt = #line) throws -> Double {
        let bodies = try design(json).bodies
        precondition(bodies.count == 1, "\(bodies.count) bodies", line: line)
        return bodies[0].volume
    }
    // Primitives and profiles against their formulas.
    near(try volume(#"[{"type":"create_sphere","radiusMm":10,"resultRef":"a"}]"#), 4000 * pi / 3)
    near(try volume(#"[{"type":"create_cone","radiusMm":10,"topRadiusMm":0,"heightMm":30,"resultRef":"a"}]"#), 1000 * pi)
    near(try volume(#"[{"type":"create_cone","radiusMm":0,"topRadiusMm":10,"heightMm":30,"resultRef":"a"}]"#), 1000 * pi)
    near(try volume(#"[{"type":"create_cone","radiusMm":10,"topRadiusMm":5,"heightMm":12,"resultRef":"a"}]"#), 700 * pi)
    let torus = try design(#"[{"type":"create_torus","radiusMm":20,"tubeRadiusMm":4,"resultRef":"a"}]"#).bodies[0]
    near(torus.volume, 640 * pi * pi)
    near(Double(torus.maximum.z), 4)
    // A slot with bulging ends and a bore, extruded to both sides.
    let slot = """
    [{"type":"create_polygon","plane":"XY","pointsMm":[[-10,-5],[10,-5],[10,5],[-10,5]],"arcsDegrees":[0,180,0,180],"holesMm":[[0,0,2]],"resultRef":"s"},
     {"type":"extrude","target":"s","heightMm":6,"reverseMm":4,"resultRef":"a"}]
    """
    let slotted = try design(slot).bodies[0]
    near(slotted.volume, (200 + 25 * pi - 4 * pi) * 10)
    near(Double(slotted.minimum.z), -4)
    near(try volume("""
    [{"type":"create_ellipse","plane":"XZ","xMm":0,"yMm":0,"radiusMm":10,"radiusVMm":5,"resultRef":"s"},
     {"type":"extrude","target":"s","heightMm":3,"reverseMm":0,"resultRef":"a"}]
    """), 150 * pi)
    near(try volume("""
    [{"type":"create_polygon","plane":"XZ","pointsMm":[[5,0],[8,0],[8,10],[5,10]],"arcsDegrees":[],"holesMm":[],"resultRef":"s"},
     {"type":"revolve","target":"s","degrees":180,"resultRef":"a"}]
    """), 195 * pi)
    near(try volume("""
    [{"type":"create_path","plane":"XZ","pointsMm":[[0,0],[0,50]],"arcsDegrees":[],"resultRef":"p"},
     {"type":"sweep","target":"p","radiusMm":2,"resultRef":"a"}]
    """), 200 * pi)
    near(try volume("""
    [{"type":"create_sketch","plane":"XY","profile":"rectangle","xMm":-10,"yMm":-10,"widthMm":20,"lengthMm":20,"resultRef":"p"},
     {"type":"create_sketch","plane":"XY","profile":"rectangle","xMm":-5,"yMm":-5,"widthMm":10,"lengthMm":10,"resultRef":"q"},
     {"type":"loft","target":"p","tool":"q","heightMm":30,"resultRef":"a"}]
    """), 7000)

    // The face numbers of a box and the local axes promised in the guide.
    let box = #"{"type":"create_box","widthMm":60,"lengthMm":40,"heightMm":10,"resultRef":"b"}"#
    let sizes: [(SIMD3<Double>)] = [[62, 40, 10], [62, 40, 10], [60, 42, 10], [60, 42, 10], [60, 40, 12], [60, 40, 12]]
    for face in 1...6 {
        let body = try design("[\(box),{\"type\":\"press_face\",\"target\":\"b\",\"faceNumber\":\(face),\"distanceMm\":2,\"resultRef\":\"a\"}]").bodies[0]
        for i in 0..<3 { near(body.dimensions[i], sizes[face - 1][i]) }
        let low = face % 2 == 1, axis = (face - 1) / 2
        near(Double(body.minimum[axis]), low ? -2 : 0)
        // Local (3,2) must move the boss as documented: X or Y first, then the second axis with its sign.
        let boss = try design("""
        [\(box),{"type":"emboss","target":"b","faceNumber":\(face),"pointsMm":[[2,1],[4,1],[4,3],[2,3]],"arcsDegrees":[],"holesMm":[],"depthMm":20,"resultRef":"a"}]
        """).bodies[0]
        near(boss.volume, 24080)
        let center = [30.0, 20, 5], outward = low ? -1.0 : 1.0
        let expected: SIMD3<Double> = switch face {
        case 1: [0, 3, -2]
        case 2: [0, 3, 2]
        case 3: [3, 0, 2]
        case 4: [3, 0, -2]
        case 5: [3, -2, 0]
        default: [3, 2, 0]
        }
        let depth = [60.0, 40, 10][axis] / 2
        for i in 0..<3 {
            let place = i == axis ? center[i] + outward * (depth + 10) : center[i] + expected[i]
            // Center of mass of the box and the boss together.
            near(boss.centroid[i], (24000 * center[i] + 80 * place) / 24080, 1e-4)
        }
    }
    near(try volume("[\(box),{\"type\":\"engrave\",\"target\":\"b\",\"faceNumber\":6,\"pointsMm\":[[-5,-5],[5,-5],[5,5],[-5,5]],\"arcsDegrees\":[],\"holesMm\":[],\"depthMm\":2,\"resultRef\":\"a\"}]"), 23800)

    // Holes and patterns.
    near(try volume("[\(box),{\"type\":\"hole_grid\",\"target\":\"b\",\"axis\":\"+Z\",\"xMm\":30,\"yMm\":20,\"diameterMm\":4,\"countersinkMm\":0,\"columns\":3,\"rows\":2,\"pitchUMm\":20,\"pitchVMm\":20,\"resultRef\":\"a\"}]"), 24000 - 240 * pi)
    let disk = #"{"type":"create_cylinder","radiusMm":30,"heightMm":5,"resultRef":"d"}"#
    near(try volume("[\(disk),{\"type\":\"hole_ring\",\"target\":\"d\",\"axis\":\"+Z\",\"xMm\":0,\"yMm\":0,\"diameterMm\":4,\"countersinkMm\":0,\"count\":6,\"radiusMm\":20,\"degrees\":0,\"resultRef\":\"a\"}]"), 4380 * pi)
    let around = #""count":6,"dxMm":0,"dyMm":0,"dzMm":0,"axis":"Z","degrees":60,"pivotMm":[0,0,0]"#
    func pin(_ height: Int, _ z: Int) -> String {
        """
        {"type":"create_cylinder","radiusMm":2,"heightMm":\(height),"resultRef":"c"},
        {"type":"transform","target":"c","dxMm":20,"dyMm":0,"dzMm":\(z),"axis":"Z","degrees":0,"copy":false,"resultRef":"t"}
        """
    }
    near(try volume("[\(disk),\(pin(7, -1)),{\"type\":\"pattern_subtract\",\"target\":\"d\",\"tool\":\"t\",\(around),\"resultRef\":\"a\"}]"), 4380 * pi)
    let crown = "[\(disk),\(pin(10, 4)),{\"type\":\"pattern_union\",\"target\":\"d\",\"tool\":\"t\",\(around),\"resultRef\":\"a\"}]"
    near(try volume(crown), (4500 + 6 * 36) * pi)
    let legs = try design("[\(pin(10, 0)),{\"type\":\"pattern_copies\",\"target\":\"t\",\(around)}]").bodies
    precondition(legs.count == 6)
    for (i, leg) in legs.enumerated() {
        let angle = Double(i) * pi / 3
        near(leg.centroid.x, 20 * cos(angle)); near(leg.centroid.y, 20 * sin(angle))
    }
    let stairs = try design("""
    [{"type":"create_box","widthMm":10,"lengthMm":30,"heightMm":5,"resultRef":"p"},{"type":"create_box","widthMm":10,"lengthMm":30,"heightMm":5,"resultRef":"q"},
     {"type":"pattern_union","target":"p","tool":"q","count":4,"dxMm":8,"dyMm":0,"dzMm":4,"axis":"Z","degrees":0,"pivotMm":[0,0,0],"resultRef":"a"}]
    """).bodies[0]
    near(stairs.dimensions.x, 34); near(stairs.dimensions.z, 17)
    // Turning about an axis away from the body, on each axis.
    for (axis, expected) in [("X", SIMD3(5.0, -5, 5)), ("Y", SIMD3(5.0, 5, -5)), ("Z", SIMD3(-5.0, 5, 5))] {
        let turned = try design("""
        [{"type":"create_box","widthMm":10,"lengthMm":10,"heightMm":10,"resultRef":"b"},
         {"type":"rotate_about","target":"b","axis":"\(axis)","degrees":90,"pivotMm":[0,0,0],"copy":false,"resultRef":"a"}]
        """).bodies[0]
        for i in 0..<3 { near(turned.centroid[i], expected[i]) }
    }

    // Components and placement.
    let gears = try design(#"[{"type":"create_gear","teeth":24,"moduleMm":1.5,"thicknessMm":8,"boreMm":6,"resultRef":"g"},{"type":"create_gear","teeth":36,"moduleMm":1.5,"thicknessMm":8,"boreMm":0,"resultRef":"h"},{"type":"mesh_gears","target":"g","tool":"h","degrees":0,"resultRef":"a"}]"#).bodies
    precondition(gears.count == 2)
    let bearing = try volume(#"[{"type":"create_bearing","boreMm":8,"outerMm":22,"widthMm":7,"ballMm":4,"count":7,"resultRef":"a"}]"#)
    precondition(bearing > 0)
    for part in ["bolt", "nut", "washer", "stud"] {
        let solid = try volume(#"[{"type":"create_fastener","part":"\#(part)","metric":6,"lengthMm":16,"resultRef":"a"}]"#)
        precondition(solid > 0, part)
    }
    near(try volume(#"[{"type":"create_sheet","legsMm":[40,20,30],"anglesDegrees":[90,-90],"widthMm":30,"thicknessMm":2,"radiusMm":3,"kFactor":0.4,"resultRef":"a"}]"#), (180 + 8 * pi) * 30)
    let stacked = try design("[\(disk),\(box),{\"type\":\"align\",\"target\":\"d\",\"tool\":\"b\",\"axis\":\"Z\",\"gapMm\":1,\"resultRef\":\"a\"}]").bodies
    near(Double(stacked[1].minimum.z), 6); near(stacked[1].centroid.x, 0)

    // Editing in place, relinking, deletion, material and finish.
    let plate = try design("[\(box),{\"type\":\"through_hole\",\"target\":\"b\",\"axis\":\"+Z\",\"xMm\":30,\"yMm\":20,\"diameterMm\":8,\"resultRef\":\"h\"},{\"type\":\"fillet\",\"target\":\"h\",\"radiusMm\":1,\"allEdges\":true,\"resultRef\":\"f\"},\(disk)]").project
    let ids = plate.features.map(\.id.uuidString)
    let wider = try design("[{\"type\":\"create_box\",\"widthMm\":80,\"lengthMm\":40,\"heightMm\":10,\"resultRef\":\"\(ids[0])\"}]", on: plate)
    precondition(wider.project.features.map(\.id) == plate.features.map(\.id))
    near(wider.bodies[0].dimensions.x, 80)
    let filled = try design("[{\"type\":\"remove_feature\",\"featureId\":\"\(ids[1])\"}]", on: plate)
    precondition(filled.project.features.count == 3 && filled.bodies.count == 2 && filled.bodies[0].volume > 23500)
    let single = try design("[{\"type\":\"delete_body\",\"target\":\"\(ids[2])\"}]", on: plate)
    precondition(single.project.features.map(\.id.uuidString) == [ids[3]] && single.bodies.count == 1)
    let painted = try design("[{\"type\":\"set_material\",\"target\":\"\(ids[2])\",\"materialName\":\"Aluminio 6061\",\"densityGcm3\":2.7,\"youngGPa\":69},{\"type\":\"set_finish\",\"target\":\"\(ids[2])\",\"finish\":\"Cobre\"}]", on: plate).bodies[0]
    precondition(painted.material?.name == "Aluminio 6061" && painted.material?.youngModulus == 69 && painted.finish == .copper)

    // The reason goes back to the model, so it must say which operation and why.
    rejected("[\(box),{\"type\":\"fillet\",\"target\":\"zz\",\"radiusMm\":1,\"allEdges\":true}]", "Operación 2 (fillet): target «zz»")
    rejected(#"[{"type":"create_polygon","plane":"XY","pointsMm":[[0,0],[1,0],[0,1]],"arcsDegrees":[10]}]"#, "3 ángulos")
    rejected(#"[{"type":"create_sphere"}]"#, "falta radiusMm")
    rejected(#"[{"type":"warp"}]"#, "desconocido")
    rejected("[\(box),\(box)]", "resultRef")
    rejected("[{\"type\":\"create_sphere\",\"radiusMm\":3,\"resultRef\":\"\(ids[0])\"}]", on: plate, "sustituir")
    rejected("[{\"type\":\"delete_body\",\"target\":\"\(ids[0])\"}]", on: plate, "depende")
    rejected("[\(disk),\(pin(10, 40)),{\"type\":\"pattern_union\",\"target\":\"d\",\"tool\":\"t\",\(around)}]", "único sólido")

    // A whole object: a vented wheel with hub, spokes and rounded rim.
    let wheel = try design("""
    [{"type":"create_polygon","plane":"XZ","pointsMm":[[40,0],[50,0],[50,12],[40,12]],"arcsDegrees":[0,40,0,0],"holesMm":[],"resultRef":"p"},
     {"type":"revolve","target":"p","degrees":360,"resultRef":"rim"},
     {"type":"create_cylinder","radiusMm":10,"heightMm":14,"resultRef":"hub"},
     {"type":"create_box","widthMm":36,"lengthMm":6,"heightMm":8,"resultRef":"bar"},
     {"type":"transform","target":"bar","dxMm":6,"dyMm":-3,"dzMm":2,"axis":"Z","degrees":0,"copy":false,"resultRef":"spoke"},
     {"type":"pattern_union","target":"hub","tool":"spoke","count":5,"dxMm":0,"dyMm":0,"dzMm":0,"axis":"Z","degrees":72,"pivotMm":[0,0,0],"resultRef":"star"},
     {"type":"union","target":"rim","tool":"star","resultRef":"wheel"},
     {"type":"through_hole","target":"wheel","axis":"+Z","xMm":0,"yMm":0,"diameterMm":8,"resultRef":"done"}]
    """).bodies
    precondition(wheel.count == 1 && wheel[0].isClosedMesh() && wheel[0].dimensions.z == 14)
    // Documents saved before rotation pivots keep opening.
    let old = try JSONDecoder().decode(Placement.self, from: Data(#"{"x":1,"y":2,"z":3,"axis":"Z","degrees":4,"copy":true}"#.utf8))
    precondition(old.pivot == nil && old.resolved(about: [9, 9, 9]) == old)
    print("Design catalog: primitives, profiles, patterns, components, edits and correctable errors passed.")
}
