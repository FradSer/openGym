// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import CoreGraphics

/// Parses the SVG path commands used by the upstream MuscleMap artwork.
/// Unsupported commands and malformed input fail instead of producing partial artwork.
enum SVGPathParser {
    struct ParseError: Error, CustomStringConvertible {
        let offset: Int
        let reason: String
        var description: String { "SVG path byte \(offset): \(reason)" }
    }

    static func parse(_ source: String) throws -> Path {
        var parser = Parser(bytes: Array(source.utf8))
        return try parser.parse()
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0
        var numericToken = false
        var path = Path()
        var current = CGPoint.zero
        var subpathStart: CGPoint?

        func error(_ reason: String) -> ParseError { .init(offset: index, reason: reason) }
        func isDigit(_ byte: UInt8) -> Bool { byte >= 48 && byte <= 57 }
        func isLetter(_ byte: UInt8) -> Bool {
            (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
        }
        mutating func whitespace() {
            while index < bytes.count && [9, 10, 13, 32].contains(bytes[index]) { index += 1 }
        }
        mutating func separator() throws {
            whitespace()
            if index < bytes.count && bytes[index] == 44 {
                guard numericToken else { throw error("unexpected comma") }
                index += 1
                whitespace()
                guard index < bytes.count && bytes[index] != 44 else { throw error("missing number after comma") }
            }
        }
        mutating func number() throws -> Double {
            try separator()
            let start = index
            if index < bytes.count && (bytes[index] == 43 || bytes[index] == 45) { index += 1 }
            var digits = 0
            while index < bytes.count && isDigit(bytes[index]) { index += 1; digits += 1 }
            if index < bytes.count && bytes[index] == 46 {
                index += 1
                while index < bytes.count && isDigit(bytes[index]) { index += 1; digits += 1 }
            }
            guard digits > 0 else { throw error("expected a number") }
            if index < bytes.count && (bytes[index] == 69 || bytes[index] == 101) {
                index += 1
                if index < bytes.count && (bytes[index] == 43 || bytes[index] == 45) { index += 1 }
                let exponent = index
                while index < bytes.count && isDigit(bytes[index]) { index += 1 }
                guard index > exponent else { throw error("missing exponent digits") }
            }
            guard let result = Double(String(decoding: bytes[start..<index], as: UTF8.self)), result.isFinite else {
                throw error("non-finite number")
            }
            numericToken = true
            return result
        }
        mutating func flag() throws -> Bool {
            try separator()
            guard index < bytes.count, bytes[index] == 48 || bytes[index] == 49 else {
                throw error("arc flag must be 0 or 1")
            }
            let result = bytes[index] == 49
            index += 1
            numericToken = true
            return result
        }
        func point(_ x: Double, _ y: Double) throws -> CGPoint {
            guard x.isFinite, y.isFinite else { throw error("non-finite coordinate") }
            return CGPoint(x: x, y: y)
        }
        mutating func readPoint(relative: Bool, origin: CGPoint) throws -> CGPoint {
            let x = try number()
            let y = try number()
            return try point(x + (relative ? Double(origin.x) : 0), y + (relative ? Double(origin.y) : 0))
        }

        mutating func parse() throws -> Path {
            var command: UInt8?
            while true {
                whitespace()
                if index == bytes.count { return path }
                if isLetter(bytes[index]) {
                    command = bytes[index]
                    index += 1
                    numericToken = false
                }
                guard let token = command else { throw error("expected a path command") }
                let relative = token >= 97
                let upper = relative ? token - 32 : token
                guard [77, 76, 72, 86, 67, 81, 65, 90].contains(upper) else {
                    throw error("unsupported command \(String(UnicodeScalar(token)))")
                }
                if upper == 90 {
                    guard let start = subpathStart else { throw error("close before moveto") }
                    path.closeSubpath()
                    current = start
                    command = nil
                    continue
                }
                guard upper == 77 || subpathStart != nil else { throw error("path must begin with moveto") }
                let origin = current
                switch upper {
                case 77:
                    current = try readPoint(relative: relative, origin: origin)
                    subpathStart = current
                    path.move(to: current)
                    // Further coordinate pairs after moveto are implicit lineto commands.
                    command = relative ? 108 : 76
                case 76:
                    current = try readPoint(relative: relative, origin: origin)
                    path.addLine(to: current)
                case 72:
                    let value = try number()
                    current = try point(value + (relative ? Double(origin.x) : 0), Double(origin.y))
                    path.addLine(to: current)
                case 86:
                    let value = try number()
                    current = try point(Double(origin.x), value + (relative ? Double(origin.y) : 0))
                    path.addLine(to: current)
                case 67:
                    let first = try readPoint(relative: relative, origin: origin)
                    let second = try readPoint(relative: relative, origin: origin)
                    current = try readPoint(relative: relative, origin: origin)
                    path.addCurve(to: current, control1: first, control2: second)
                case 81:
                    let control = try readPoint(relative: relative, origin: origin)
                    current = try readPoint(relative: relative, origin: origin)
                    path.addQuadCurve(to: current, control: control)
                case 65:
                    let rx = try number()
                    let ry = try number()
                    let rotation = try number()
                    let large = try flag()
                    let sweep = try flag()
                    let end = try readPoint(relative: relative, origin: origin)
                    try arc(to: end, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep)
                    current = end
                default: throw error("unsupported command")
                }
            }
        }

        /// SVG endpoint-to-center conversion; approximate each <=90 degree span
        /// with a cubic Bézier, keeping the final SVG endpoint exact.
        mutating func arc(to end: CGPoint, rx rawRX: Double, ry rawRY: Double,
                          rotation: Double, large: Bool, sweep: Bool) throws {
            if current == end { return }
            var rx = abs(rawRX)
            var ry = abs(rawRY)
            if rx == 0 || ry == 0 { path.addLine(to: end); return }
            let phi = rotation.truncatingRemainder(dividingBy: 360) * .pi / 180
            let cosine = cos(phi), sine = sin(phi)
            let dx = Double(current.x) / 2 - Double(end.x) / 2
            let dy = Double(current.y) / 2 - Double(end.y) / 2
            let xp = cosine * dx + sine * dy
            let yp = -sine * dx + cosine * dy
            let correction = hypot(xp / rx, yp / ry)
            guard correction.isFinite else { throw error("arc radii exceed finite precision") }
            if correction > 1 { rx *= correction; ry *= correction }
            guard rx.isFinite, ry.isFinite else { throw error("non-finite corrected arc radii") }
            let nx = xp / rx, ny = yp / ry
            let denominator = nx * nx + ny * ny
            guard denominator.isFinite, denominator > 0 else { throw error("degenerate arc center") }
            let sign = large == sweep ? -1.0 : 1.0
            let coefficient = sign * sqrt(max(0, (1 - denominator) / denominator))
            let cxp = coefficient * rx * ny
            let cyp = -coefficient * ry * nx
            let cx = cosine * cxp - sine * cyp + Double(current.x) / 2 + Double(end.x) / 2
            let cy = sine * cxp + cosine * cyp + Double(current.y) / 2 + Double(end.y) / 2
            let ux = (xp - cxp) / rx, uy = (yp - cyp) / ry
            let vx = (-xp - cxp) / rx, vy = (-yp - cyp) / ry
            let startAngle = atan2(uy, ux)
            var delta = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            if sweep && delta < 0 { delta += 2 * .pi }
            if !sweep && delta > 0 { delta -= 2 * .pi }
            guard [cx, cy, ux, uy, vx, vy, startAngle, delta].allSatisfy(\.isFinite) else {
                throw error("non-finite arc conversion")
            }
            let count = max(1, Int(ceil(abs(delta) / (.pi / 2))))
            let step = delta / Double(count)
            func ellipse(_ angle: Double) throws -> CGPoint {
                try point(cx + rx * cosine * cos(angle) - ry * sine * sin(angle),
                          cy + rx * sine * cos(angle) + ry * cosine * sin(angle))
            }
            func derivative(_ angle: Double) throws -> CGPoint {
                try point(-rx * cosine * sin(angle) - ry * sine * cos(angle),
                          -rx * sine * sin(angle) + ry * cosine * cos(angle))
            }
            for segment in 0..<count {
                let a = startAngle + Double(segment) * step
                let b = a + step
                let factor = 4 / 3 * tan(step / 4)
                let first = try ellipse(a), last = try ellipse(b)
                let firstDerivative = try derivative(a), lastDerivative = try derivative(b)
                let control1 = try point(Double(first.x) + factor * Double(firstDerivative.x),
                                         Double(first.y) + factor * Double(firstDerivative.y))
                let control2 = try point(Double(last.x) - factor * Double(lastDerivative.x),
                                         Double(last.y) - factor * Double(lastDerivative.y))
                path.addCurve(to: segment == count - 1 ? end : last, control1: control1, control2: control2)
            }
        }
    }
}
