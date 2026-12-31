import SwiftUI

extension Operation {
    /// The profile this operation turns into solids, one region at a time.
    var regionSketch: UUID? {
        switch self {
        case .extrude(let id, _), .twoSided(let id, _, _), .revolve(let id, _), .relief(let id, _, _): id
        default: nil
        }
    }
    /// A relief or a cut uses up the body of its face, so it takes a single region.
    var takesOneRegion: Bool { if case .relief = self { true } else { false } }
}

extension PolygonSketch {
    /// Empty when the boundaries make no sense: the step itself says why.
    var regionChoices: [UUID] { (try? regionIDs(parents: regionParents())) ?? [] }

    func regionName(_ id: UUID) -> String {
        if let h = openingIDs?.firstIndex(of: id), openings.indices.contains(h) {
            return "Círculo \(h+1) · radio \(openings[h].z.formatted()) mm"
        }
        return contours.first { contourID($0.lowerBound) == id }.map(contourName) ?? "Región que ya no existe"
    }
}

extension Feature {
    /// One operation for each chosen region. The first keeps the identity of the step.
    var perRegion: [Feature] {
        guard let regions, regions.count > 1 else { return [self] }
        return regions.enumerated().map { k, region in
            var step = self
            if k > 0 { step.id = UUID(derivedFrom: "\(id.uuidString)/\(region.uuidString)") }
            step.regions = [region]
            return step
        }
    }
}

/// Whether the profile asks for a choice that has not been made.
func needsRegion(_ chosen: [UUID]?, among choices: [UUID]) -> Bool {
    guard !choices.isEmpty else { return false }
    guard let chosen else { return choices.count > 1 }
    return chosen.isEmpty || !chosen.allSatisfy(choices.contains)
}

struct RegionPicker: View {
    let sketch: PolygonSketch
    let choices: [UUID]
    let several: Bool
    @Binding var chosen: [UUID]?

    var body: some View {
        if several {
            Section("Regiones") {
                ForEach(choices, id: \.self) { id in
                    Toggle(sketch.regionName(id), isOn: Binding(get: { chosen?.contains(id) == true }, set: { on in
                        let next = choices.filter { $0 == id ? on : chosen?.contains($0) == true }
                        chosen = next.isEmpty ? nil : next
                    }))
                }
                Text(needsRegion(chosen, among: choices) ? "Elige al menos una región." : "Cada región elegida crea su propio cuerpo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Picker("Región", selection: Binding(get: { chosen?.first.flatMap { choices.contains($0) ? $0 : nil } },
                                                set: { chosen = $0.map { [$0] } })) {
                Text("Sin elegir").tag(UUID?.none)
                ForEach(choices, id: \.self) { Text(sketch.regionName($0)).tag(UUID?.some($0)) }
            }
            if needsRegion(chosen, among: choices) {
                Text("Este paso usa una sola región. Elígela.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
