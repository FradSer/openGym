// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import CoreGraphics
import Foundation

/// Exact upstream body-paths.js geometry, derived from MuscleMap by Melih Colpan
/// under MIT. See repository-root NOTICE.md, "Body diagram geometry".
/// Original SVG d strings and viewBoxes remain in Resources/BodyMapGeometry.json.
enum BodyMapGeometry {
    static let muscleIDs = [
        "trapezius", "deltoids", "chest", "upper-back", "serratus",
        "biceps", "triceps", "forearm", "abs", "obliques", "lower-back",
        "gluteal", "quadriceps", "hamstring", "adductors", "hip-flexors", "calves", "tibialis"
    ]
    static let inertIDs = ["head", "hair", "neck", "hands", "feet", "knees", "ankles"]

    struct Diagram: Sendable {
        let viewBox: CGRect
        let paths: [String: Path]
    }
    private struct RawDiagram: Decodable {
        let vb: String
        let p: [String: [String]]
    }
    private struct RawBody: Decodable {
        let front: RawDiagram
        let back: RawDiagram
    }
    private struct Loaded: Sendable {
        let rawJSON: String
        let diagrams: [String: Diagram]
    }
    private enum GeometryError: Error {
        case missingResource, invalidResource, invalidViewBox(String), invalidParts
        case invalidPath(String)
    }

    /// The untouched JSON resource, retained for upstream consistency checks.
    static var rawJSON: String? { loaded?.rawJSON }

    static func diagram(body: String, back: Bool) -> Diagram? {
        let selected = body == "female" ? "female" : "male"
        return loaded?.diagrams[selected + (back ? ".back" : ".front")]
    }

    private static let loaded: Loaded? = {
        do {
            guard let url = Bundle.main.url(forResource: "BodyMapGeometry", withExtension: "json") else {
                throw GeometryError.missingResource
            }
            let data = try Data(contentsOf: url)
            guard data.count <= 1_048_576, let raw = String(data: data, encoding: .utf8) else {
                throw GeometryError.invalidResource
            }
            let bodies = try JSONDecoder().decode([String: RawBody].self, from: data)
            guard Set(bodies.keys) == Set(["male", "female"]) else { throw GeometryError.invalidResource }
            let known = Set(muscleIDs + inertIDs)
            var diagrams: [String: Diagram] = [:]
            for (body, value) in bodies {
                for (side, source) in [("front", value.front), ("back", value.back)] {
                    let fields = source.vb.split(whereSeparator: { $0.isWhitespace || $0 == "," })
                    let numbers = fields.compactMap { Double($0) }
                    guard fields.count == 4, numbers.count == 4, numbers.allSatisfy(\.isFinite),
                          numbers[2] > 0, numbers[3] > 0 else {
                        throw GeometryError.invalidViewBox(source.vb)
                    }
                    guard !source.p.isEmpty, Set(source.p.keys).isSubset(of: known) else {
                        throw GeometryError.invalidParts
                    }
                    var paths: [String: Path] = [:]
                    for (part, sources) in source.p {
                        guard !sources.isEmpty else { throw GeometryError.invalidParts }
                        var combined = Path()
                        for (index, d) in sources.enumerated() {
                            let parsed: Path
                            do { parsed = try SVGPathParser.parse(d) }
                            catch {
                                throw GeometryError.invalidPath("\(body).\(side).\(part)[\(index)]: \(error)")
                            }
                            guard !parsed.isEmpty else { throw GeometryError.invalidParts }
                            combined.addPath(parsed)
                        }
                        paths[part] = combined
                    }
                    diagrams[body + "." + side] = Diagram(
                        viewBox: CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]),
                        paths: paths)
                }
            }
            return Loaded(rawJSON: raw, diagrams: diagrams)
        } catch {
            #if DEBUG
            assertionFailure("BodyMapGeometry could not load the complete upstream artwork: \(error)")
            #endif
            return nil
        }
    }()
}
