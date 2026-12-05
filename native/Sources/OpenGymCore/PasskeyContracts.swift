// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum PasskeyContractError: Error, LocalizedError {
    case malformed, relyingPartyMismatch, unsupportedOptions, expired
    public var errorDescription: String? {
        switch self {
        case .malformed: return GymLocalization.string("通行密钥响应格式无效；未开始系统认证。")
        case .relyingPartyMismatch: return GymLocalization.string("通行密钥 RP 与所选 HTTPS 服务器不一致。")
        case .unsupportedOptions: return GymLocalization.string("服务器要求了此原生客户端尚未支持的认证选项。")
        case .expired: return GymLocalization.string("认证请求已过期，请重新获取；不会自动重复提交。")
        }
    }
}

/// WebAuthn wire-format conversion only. No credentials, HTTP or platform API access.
public struct PasskeyChallenge: Sendable {
    public let id: String
    public let relyingParty: String
    public let challenge: Data
    public let userID: Data?
    public let username: String?
    public let allowedIDs: [Data]
    public let excludedIDs: [Data]
    public let verification: String
    public let createdAt: Date
    public var registration: Bool { userID != nil }
    public init(response: JSONValue, server: String, registration: Bool, now: Date = Date()) throws {
        guard let root = response.object, let id = root["cid"]?.string, !id.isEmpty,
              let options = root["options"]?.object, let encoded = options["challenge"]?.string else { throw PasskeyContractError.malformed }
        guard let url = URLComponents(string: server), url.scheme == "https", let host = url.host?.lowercased(), url.user == nil, url.password == nil else { throw PasskeyContractError.relyingPartyMismatch }
        let rp = (registration ? options["rp"]?.object?["id"]?.string : options["rpId"]?.string) ?? host
        // Exact host is intentionally conservative: a parent-domain RP requires separate app configuration review.
        guard rp.lowercased() == host else { throw PasskeyContractError.relyingPartyMismatch }
        self.id = id; relyingParty = rp; challenge = try Self.decodeBase64URL(encoded); createdAt = now
        guard challenge.count >= 16, challenge.count <= 1024 else { throw PasskeyContractError.malformed }
        let uv = (registration ? options["authenticatorSelection"]?.object?["userVerification"]?.string : options["userVerification"]?.string) ?? "preferred"
        guard ["preferred", "required", "discouraged"].contains(uv) else { throw PasskeyContractError.unsupportedOptions }
        verification = uv
        if let extensions = options["extensions"] { guard let object = extensions.object else { throw PasskeyContractError.malformed }; guard object.isEmpty else { throw PasskeyContractError.unsupportedOptions } }
        if let selection = options["authenticatorSelection"], selection.object == nil { throw PasskeyContractError.malformed }
        if registration {
            guard let user = options["user"]?.object, let uid = user["id"]?.string, let name = user["name"]?.string, !name.isEmpty else { throw PasskeyContractError.malformed }
            userID = try Self.decodeBase64URL(uid); username = name
            guard let userID, !userID.isEmpty, userID.count <= 64 else { throw PasskeyContractError.malformed }
            if let attachment = options["authenticatorSelection"]?.object?["authenticatorAttachment"]?.string, attachment != "platform" { throw PasskeyContractError.unsupportedOptions }
            if let attestation = options["attestation"]?.string, attestation != "none" { throw PasskeyContractError.unsupportedOptions }
            guard let algorithms = options["pubKeyCredParams"]?.array, algorithms.contains(where: { $0.object?["type"]?.string == "public-key" && $0.object?["alg"]?.number == -7 }) else { throw PasskeyContractError.unsupportedOptions }
        } else { userID = nil; username = nil }
        func credentials(_ key: String) throws -> [Data] {
            guard let value = options[key] else { return [] }
            guard let rows = value.array, rows.count <= 128 else { throw PasskeyContractError.malformed }
            return try rows.map { row in
                guard let raw = row.object, raw["type"]?.string == "public-key", let id = raw["id"]?.string else { throw PasskeyContractError.malformed }
                return try Self.decodeBase64URL(id)
            }
        }
        allowedIDs = try credentials("allowCredentials"); excludedIDs = try credentials("excludeCredentials")
    }
    public func checkPlatformSupport() throws {
        guard excludedIDs.isEmpty else { throw PasskeyContractError.unsupportedOptions }
    }
    public func checkFresh(now: Date = Date()) throws {
        guard now >= createdAt, now.timeIntervalSince(createdAt) < 240 else { throw PasskeyContractError.expired }
    }
    public static func decodeBase64URL(_ value: String) throws -> Data {
        guard !value.isEmpty, value.utf8.count <= 131072, value.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil, value.count % 4 != 1 else { throw PasskeyContractError.malformed }
        let padded = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - value.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), encodeBase64URL(data) == value else { throw PasskeyContractError.malformed }
        return data
    }
    public static func encodeBase64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func credential(id: Data, clientData: Data, attestation: Data? = nil, authenticatorData: Data? = nil, signature: Data? = nil, userHandle: Data? = nil) throws -> JSONValue {
        guard !id.isEmpty, !clientData.isEmpty else { throw PasskeyContractError.malformed }
        var response: [String: JSONValue] = ["clientDataJSON": .string(encodeBase64URL(clientData))]
        if let attestation, !attestation.isEmpty {
            guard authenticatorData == nil, signature == nil else { throw PasskeyContractError.malformed }
            response["attestationObject"] = .string(encodeBase64URL(attestation)); response["transports"] = .array([.string("internal")])
        } else {
            guard let authenticatorData, !authenticatorData.isEmpty, let signature, !signature.isEmpty else { throw PasskeyContractError.malformed }
            response["authenticatorData"] = .string(encodeBase64URL(authenticatorData)); response["signature"] = .string(encodeBase64URL(signature)); response["userHandle"] = userHandle.map { .string(encodeBase64URL($0)) } ?? .null
        }
        return .object(["id": .string(encodeBase64URL(id)), "rawId": .string(encodeBase64URL(id)), "type": .string("public-key"), "authenticatorAttachment": .string("platform"), "clientExtensionResults": .object([:]), "response": .object(response)])
    }
}

public struct AccountPasskey: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let created: String?
    public let lastUsed: String?
    public static func list(_ response: JSONValue) throws -> [AccountPasskey] {
        guard let rows = response.object?["passkeys"]?.array else { throw PasskeyContractError.malformed }
        var seen = Set<String>()
        return try rows.enumerated().map { index, value in
            guard let row = value.object, let id = row["id"]?.string, !id.isEmpty, seen.insert(id).inserted else { throw PasskeyContractError.malformed }
            return AccountPasskey(id: id, name: row["name"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? GymLocalization.string("通行密钥 \(String(index + 1))"), created: row["created"]?.string, lastUsed: row["lastUsed"]?.string)
        }
    }
}

public enum AccountResponseContract {
    /// A 2xx response alone is never evidence that an account mutation succeeded.
    public static func validate(_ response: JSONValue, path: String) throws {
        guard let object = response.object else { throw PasskeyContractError.malformed }
        let base = path.components(separatedBy: "?")[0]
        let authentication = ["/api/login/password", "/api/register/password", "/api/login/password-reset", "/api/login/verify", "/api/register/verify", "/api/device-link/verify", "/api/pair/redeem"]
        if authentication.contains(base) {
            guard let id = object["user"]?.object?["id"]?.string, !id.isEmpty else { throw PasskeyContractError.malformed }
            if base == "/api/pair/redeem" { guard let token = object["token"]?.string, !token.isEmpty else { throw PasskeyContractError.malformed } }
        } else if base == "/api/account/device-link" || base == "/api/pair/create" {
            guard let code = object["code"]?.string, !code.isEmpty else { throw PasskeyContractError.malformed }
        } else if base == "/api/account/passkeys/options" {
            guard let cid = object["cid"]?.string, !cid.isEmpty, object["options"]?.object != nil else { throw PasskeyContractError.malformed }
        } else {
            guard object["ok"]?.bool == true else { throw PasskeyContractError.malformed }
            if base.hasPrefix("/api/account/passkeys") { _ = try AccountPasskey.list(response) }
        }
    }
}
