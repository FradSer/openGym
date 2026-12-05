// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum DeviceLinkRouteError: Error, LocalizedError {
    case invalidURL, invalidCode
    public var errorDescription: String? {
        switch self {
        case .invalidURL: return GymLocalization.string("不是受支持的 openGym HTTPS 设备链接。链接不得包含用户凭据、片段、重复或未知参数。")
        case .invalidCode: return GymLocalization.string("设备码格式无效；需要 12 位设备码（可含空格或连字符）。")
        }
    }
}

/// Matches upstream frontend/src/lib/device-link.js: origin + pathname + ?link=CODE.
/// Parsing does not trust a server, verify expiry, access a network, or authenticate.
public struct DeviceLinkRoute: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let server: String
    public let code: String
    private init(server: String, code: String) { id = UUID(); self.server = server; self.code = code }
    public static func parse(_ url: URL) throws -> DeviceLinkRoute { try parse(url.absoluteString) }
    public static func parse(_ value: String) throws -> DeviceLinkRoute {
        guard value.utf8.count <= 2048, !value.isEmpty,
              value.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }),
              var parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              let host = parts.host, !host.isEmpty, host.count <= 253,
              host.range(of: "^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$", options: .regularExpression) != nil,
              !host.contains(".."), parts.port.map({ (1...65535).contains($0) }) ?? true,
              let query = parts.queryItems, query.count == 1, query[0].name == "link", let rawCode = query[0].value else { throw DeviceLinkRouteError.invalidURL }
        let path = parts.percentEncodedPath
        // A conservative literal deployment subpath: no dot-segments, encoded separators or ambiguous decoding.
        guard path.isEmpty || path.hasPrefix("/"), !path.contains("%"), !path.contains("//"),
              path.range(of: "^[A-Za-z0-9/._~-]*$", options: .regularExpression) != nil,
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw DeviceLinkRouteError.invalidURL }
        guard rawCode.count <= 32, rawCode.range(of: "^[A-Za-z2-9 -]+$", options: .regularExpression) != nil else { throw DeviceLinkRouteError.invalidCode }
        let cleaned = rawCode.uppercased().filter { $0 != " " && $0 != "-" }
        guard cleaned.count == 12, cleaned.allSatisfy({ "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".contains($0) }) else { throw DeviceLinkRouteError.invalidCode }
        let chars = Array(cleaned)
        let code = String(chars[0..<4]) + "-" + String(chars[4..<8]) + "-" + String(chars[8..<12])
        parts.scheme = "https"; parts.host = host.lowercased(); parts.query = nil; parts.fragment = nil
        guard let server = parts.string else { throw DeviceLinkRouteError.invalidURL }
        return DeviceLinkRoute(server: server, code: code)
    }
}
