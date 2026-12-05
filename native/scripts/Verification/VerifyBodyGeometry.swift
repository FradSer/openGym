// SPDX-License-Identifier: AGPL-3.0-or-later
// macOS-only, standalone parser verification; does not build or launch the iOS app.
// From repository root:
// swiftc native/iOS/OpenGymNative/SVGPathParser.swift native/scripts/Verification/VerifyBodyGeometry.swift -o /tmp/verify-body-geometry
// /tmp/verify-body-geometry
import Foundation
import SwiftUI

@main
struct VerifyBodyGeometry {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }
    private struct Diagram: Decodable { let vb: String; let p: [String: [String]] }
    private struct Body: Decodable { let front: Diagram; let back: Diagram }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        let upstream = try String(contentsOf: root.appendingPathComponent("frontend/src/lib/body-paths.js"), encoding: .utf8)
        let resource = try String(contentsOf: root.appendingPathComponent("native/iOS/Resources/BodyMapGeometry.json"), encoding: .utf8)
        guard let marker = upstream.range(of: "export default ") else { throw Failure(description: "Upstream export not found") }
        var payload = String(upstream[marker.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if payload.last == ";" { payload.removeLast() }
        var assertions = 0
        func check(_ condition: Bool, _ message: String) throws {
            assertions += 1
            guard condition else { throw Failure(description: message) }
        }
        try check(resource.trimmingCharacters(in: .whitespacesAndNewlines) == payload,
                  "Resource must preserve the exact upstream JSON payload, including every d and viewBox")
        let bodies = try JSONDecoder().decode([String: Body].self, from: Data(resource.utf8))
        try check(Set(bodies.keys) == Set(["male", "female"]), "Expected male and female geometry")
        let expected: [String: (String, Int)] = [
            "male.front": ("0 95 727 1280", 97), "male.back": ("718 95 727 1280", 70),
            "female.front": ("0 0 650 1450", 100), "female.back": ("823 0 650 1450", 66)
        ]
        func pointFinite(_ p: CGPoint) -> Bool { p.x.isFinite && p.y.isFinite }
        func inspect(_ path: Path, _ context: String) throws {
            try check(!path.isEmpty, "Empty path: \(context)")
            let bounds = path.boundingRect
            try check(!bounds.isNull && !bounds.isInfinite &&
                      [bounds.minX, bounds.minY, bounds.maxX, bounds.maxY, bounds.width, bounds.height].allSatisfy(\.isFinite),
                      "Non-finite path bounds: \(context)")
            var finite = true
            path.forEach { element in
                switch element {
                case .move(let p), .line(let p): finite = finite && pointFinite(p)
                case .quadCurve(let p, let c): finite = finite && pointFinite(p) && pointFinite(c)
                case .curve(let p, let c1, let c2): finite = finite && pointFinite(p) && pointFinite(c1) && pointFinite(c2)
                case .closeSubpath: break
                }
            }
            try check(finite, "Non-finite control point: \(context)")
        }
        var realPaths = 0
        for name in ["male", "female"] {
            guard let body = bodies[name] else { throw Failure(description: "Missing body \(name)") }
            for (side, diagram) in [("front", body.front), ("back", body.back)] {
                let key = name + "." + side
                guard let wanted = expected[key] else { throw Failure(description: "Unexpected diagram") }
                let count = diagram.p.values.reduce(0) { $0 + $1.count }
                try check(diagram.vb == wanted.0 && count == wanted.1, "Changed viewBox or path count: \(key)")
                for part in diagram.p.keys.sorted() {
                    var combined = Path()
                    for (index, source) in (diagram.p[part] ?? []).enumerated() {
                        let path = try SVGPathParser.parse(source)
                        try inspect(path, "\(key).\(part)[\(index)]")
                        combined.addPath(path)
                        realPaths += 1
                    }
                    try inspect(combined, key + "." + part + " combined")
                }
                print("PASS: \(key) viewBox=\(diagram.vb), paths=\(count)")
            }
        }
        try check(realPaths == 333, "Expected all 333 real upstream paths")

        func near(_ a: CGPoint?, _ b: CGPoint) -> Bool {
            guard let a else { return false }
            return abs(a.x - b.x) < 0.000001 && abs(a.y - b.y) < 0.000001
        }
        func elements(_ path: Path) -> [Path.Element] {
            var values: [Path.Element] = []
            path.forEach { values.append($0) }
            return values
        }
        let repeated = try SVGPathParser.parse("M1 2 3 4 5 6")
        try check(elements(repeated).count == 3 && near(repeated.currentPoint, CGPoint(x: 5, y: 6)), "Moveto continuation must become lineto")
        let relative = try SVGPathParser.parse("m1 1 c1 0 2 0 3 0 q1 1 2 0 h2 v-2")
        try check(near(relative.currentPoint, CGPoint(x: 8, y: -1)), "Relative controls must share each command's initial origin")
        let absolute = try SVGPathParser.parse("M0 0 H4 V5 L6 7 Q8 9 10 11 C12 13 14 15 16 17")
        try check(near(absolute.currentPoint, CGPoint(x: 16, y: 17)), "Absolute H/V/L/Q/C commands")
        let closed = try SVGPathParser.parse("M10 20 l5 -2 z l3 4")
        try check(near(closed.currentPoint, CGPoint(x: 13, y: 24)), "Close must reset current point to subpath start")
        try check(elements(closed).contains { if case .closeSubpath = $0 { return true }; return false }, "Close element must survive")
        let exponent = try SVGPathParser.parse("M1e1,-2E+0l.5-.5 1.5 2.5")
        try check(near(exponent.currentPoint, CGPoint(x: 12, y: 0)), "Exponent, adjacent signed numbers, repeated relative pairs")
        let compact = try SVGPathParser.parse("M0 0 a10 10 0 0110 10")
        let spaced = try SVGPathParser.parse("M0 0 A10 10 0 0 1 10 10")
        try check(compact == spaced && near(compact.currentPoint, CGPoint(x: 10, y: 10)), "Compact arc flags 01 must consume one digit each")
        try inspect(compact, "quarter circle")
        try check(abs(compact.boundingRect.width - 10) < 0.000001 && abs(compact.boundingRect.height - 10) < 0.000001,
                  "Quarter circle bounds must remain 10 by 10")
        let curves = elements(compact).compactMap { element -> (CGPoint, CGPoint, CGPoint)? in
            if case .curve(let end, let first, let second) = element { return (end, first, second) }
            return nil
        }
        try check(curves.count == 1, "A 90 degree arc needs exactly one cubic")
        if let c = curves.first {
            let midpoint = CGPoint(x: 0.375 * c.1.x + 0.375 * c.2.x + 0.125 * c.0.x,
                                   y: 0.375 * c.1.y + 0.375 * c.2.y + 0.125 * c.0.y)
            try check(abs(midpoint.x - sqrt(50)) < 0.000001 && abs(midpoint.y - (10 - sqrt(50))) < 0.000001,
                      "Cubic quarter circle midpoint must match the expected SVG sweep")
        }
        let large = try SVGPathParser.parse("M0 0 A10 10 0 1 0 10 10")
        try check(elements(large).count == 4 && near(large.currentPoint, CGPoint(x: 10, y: 10)), "270 degree reverse sweep must use three cubics")
        let corrected = try SVGPathParser.parse("M0 0 A1 1 0 0 1 10 0")
        try check(elements(corrected).count == 3 && near(corrected.currentPoint, CGPoint(x: 10, y: 0)), "Too-small radii must expand to a two-cubic semicircle")
        let rotated = try SVGPathParser.parse("M0 0 a20 10 35 0 1 30 20")
        try inspect(rotated, "rotated ellipse")
        try check(near(rotated.currentPoint, CGPoint(x: 30, y: 20)), "Rotated ellipse endpoint")
        let negative = try SVGPathParser.parse("M0 0 A-10 -10 0 0 1 10 10")
        try check(negative == spaced, "Negative SVG radii use their absolute values")
        let degenerate = try SVGPathParser.parse("M2 3 A0 10 0 0 1 7 8")
        try check(elements(degenerate).count == 2 && near(degenerate.currentPoint, CGPoint(x: 7, y: 8)), "Zero radius arc becomes a line")
        let coincident = try SVGPathParser.parse("M2 3 A10 10 0 0 1 2 3")
        try check(elements(coincident).count == 1, "Coincident arc endpoints draw nothing")

        let invalid = [
            "M0 0 X1 2", "M0 0 S1 2 3 4", "M0 0 L1", "M0 0 a10 10 0 2 0 3 4",
            "M0 0 a10 10 0 0 1 3", "M0 0 LNaN 1", "M0 0 L1e999 2", "M0 0 L1e 2",
            "M0,,0", "M,0 0", "M0 0,", "M0 0 junk", "L0 0", "z", "M0 0 Z 2 2",
            "M0 0 L1 1 @", "M0 0 C1 2 3 4 5", "M0 0 A1 1 0 0.1 2 3",
            "M1e308 0 l1e308 0"
        ]
        for source in invalid {
            var rejected = false
            do { _ = try SVGPathParser.parse(source) }
            catch is SVGPathParser.ParseError { rejected = true }
            try check(rejected, "Malformed path must throw ParseError instead of returning a partial path: \(source)")
        }
        print("PASS: \(realPaths) exact upstream paths; \(assertions) assertions including finite bounds/control points, SVG semantics and \(invalid.count) malformed inputs")
        print("Scope: standalone macOS parser/resource verification; no iOS build, device or UI evidence.")
    }
}
