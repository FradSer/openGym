// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Pure HTTP contract layer for state sync. No URLSession, no persistence, no token storage: the
// caller owns the transport and the credential. A browser signs in with a session cookie; a paired
// phone redeems POST /api/pair/redeem for the *same* HMAC-signed value and sends it as a Bearer
// token (docs/SELF_HOSTING.md). Every JSON body is Content-Type: application/json. One GET is
// bounded at 20 s, one PUT at 60 s (frontend/src/lib/api.js); the transport owns the deadline.

/// An HTTP failure. `data` is the whole parsed error body, including the full 409 document, so a
/// caller can merge without a second request. `code` is the server's stable reason; `retryAfter`
/// is 429's wait in seconds, from the body or the Retry-After header.
public struct ServerSyncError: Error, LocalizedError, Equatable, Sendable {
    public let status: Int
    public let code: String?
    public let data: [String: JSONValue]
    public let message: String
    public let retryAfter: Int?
    public init(status: Int, code: String? = nil, data: [String: JSONValue] = [:], message: String? = nil, retryAfter: Int? = nil) {
        self.status = status; self.code = code; self.data = data; self.retryAfter = retryAfter
        self.message = message ?? data["error"]?.string ?? "HTTP \(status)"
    }
    public var errorDescription: String? {
        switch code {
        case "conflict": return GymLocalization.string("服务器上的数据已被其他设备修改，本次未写入。")
        case "origin-mismatch": return GymLocalization.string("服务器只接受在其自身地址发起的更改；请检查 ORIGIN 与 RP_ID。")
        case "locked": return GymLocalization.string("请求过于频繁，请稍后再试。")
        default: return message
        }
    }
}

/// The transport performs the one exchange. Tests stub it with canned (Data, HTTPURLResponse); no
/// real network I/O lives in core. A cancellation-aware implementation honours task cancellation
/// (throws CancellationError) rather than returning a false success.
public protocol SyncTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// One accepted PUT /api/data, or a 409 carrying the server's document and its whole body.
public enum SyncResult: Equatable, Sendable {
    case saved(ok: Bool, ts: Double?, rev: Int, wid: String?)
    case conflict(rev: Int, state: [String: JSONValue], body: [String: JSONValue])
}

/// Outcome of a whole push. `.owed` means nothing reached the server: keep the local copy and
/// retry later. Never a fabricated success.
public enum PushOutcome: Equatable, Sendable {
    case saved(rev: Int, wid: String?, state: [String: JSONValue], attempts: Int)
    case owed(ServerSyncError, attempts: Int)
}

public enum ServerSync {
    public static let getTimeout: TimeInterval = 20
    public static let putTimeout: TimeInterval = 60
    public static let maxRetries = 2
    public static let contentType = "application/json"

    // MARK: URL safety

    /// Strip user-info, query and fragment from a URL so it never carries a credential. This is a
    /// normalizer, not a gate: use `guardURL` to reject a scheme/host that cannot be trusted.
    public static func redact(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.user = nil; parts.password = nil; parts.query = nil; parts.queryItems = nil; parts.fragment = nil
        return parts.url ?? url
    }

    /// Reject a URL that cannot be sent a credential: a non-HTTPS scheme (localhost/loopback
    /// exempt), user-info in the authority, a query, a fragment, or dot segments in the path.
    /// Throws ServerSyncError(status: 0, code: "invalid-server"). This is the gate redact feeds.
    public static func guardURL(_ url: URL) throws -> URL {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              !parts.path.contains(".."), isSecure(scheme: scheme, host: host), let clean = parts.url else {
            throw ServerSyncError(status: 0, code: "invalid-server", message: GymLocalization.string("服务器地址必须使用 HTTPS（本机除外）且不含凭据、查询或片段。"))
        }
        return clean
    }

    /// A redirect is allowed only to the exact same origin (scheme, host, port) and only when the
    /// target carries no user-info and is itself a trusted scheme/host. A Bearer token must never
    /// follow a cross-origin hop. A query on the redirect is fine; credentials are not.
    public static func allowsRedirect(from original: URL, to target: URL) -> Bool {
        guard let bc = URLComponents(url: original, resolvingAgainstBaseURL: false),
              let nc = URLComponents(url: target, resolvingAgainstBaseURL: false),
              let bs = bc.scheme?.lowercased(), let bh = bc.host?.lowercased(),
              let ns = nc.scheme?.lowercased(), let nh = nc.host?.lowercased(),
              isSecure(scheme: ns, host: nh), nc.user == nil, nc.password == nil,
              bs == ns, bh == nh, bc.port == nc.port else { return false }
        return true
    }

    private static func isSecure(scheme: String, host: String) -> Bool {
        if scheme == "https" { return true }
        if scheme == "http" { return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" }
        return false
    }

    // MARK: Request body

    /// Exact PUT /api/data body: state, baseRev, baseWid, stamped. No token, secret or
    /// Authorization field is ever part of the synced state. baseRev/baseWid are omitted when nil
    /// (the server reads absence as an unconditional write); stamped is always present.
    public static func requestBody(state: [String: JSONValue], baseRev: Int?, baseWid: String?, stamped: Bool) throws -> Data {
        // A credential must never ride along inside the document either: drop reserved top-level
        // keys if a caller accidentally passes a state built from a pairing response.
        var clean = state
        for key in ["token", "password", "authorization", "secret", "access_token", "refresh_token"] {
            clean.removeValue(forKey: key)
        }
        // api/server.js strips the in-progress session server-side; do it here too
        // so an active workout never rides into another device's merged document.
        if clean["active"] != nil { clean["active"] = .null }
        clean.removeValue(forKey: "nativeSetTimer")
        var body: [String: JSONValue] = ["state": .object(clean), "stamped": .bool(stamped)]
        if let baseRev { body["baseRev"] = .number(Double(baseRev)) }
        if let baseWid { body["baseWid"] = .string(baseWid) }
        return try JSONEncoder().encode(JSONValue.object(body))
    }

    // MARK: Response parsing

    /// 200 is {ok, ts, rev, wid}; 409 is {error:conflict, rev, state} with the whole body kept;
    /// every other status is a uniform ServerSyncError (code, retryAfter, full body). A 2xx whose
    /// body is not JSON is an error: a proxy's login page must never look like a saved write.
    public static func parseResponse(_ data: Data, _ response: HTTPURLResponse) throws -> SyncResult {
        let body = (try? JSONDecoder().decode(JSONValue.self, from: data))?.object ?? [:]
        switch response.statusCode {
        case 200:
            guard body["ok"]?.bool == true, let rev = int(body["rev"]) else {
                throw ServerSyncError(status: 200, data: body, message: GymLocalization.string("服务器返回的数据不是 openGym 的写入结果。"))
            }
            return .saved(ok: true, ts: body["ts"]?.number, rev: rev, wid: body["wid"]?.string)
        case 409:
            // Only the openGym conflict document is mergeable. A 409 from another route
            // (name-taken, ...), a proxy's HTML page, or a truncated body must not be mistaken
            // for the server's document: that would be merged and retried against baseRev 0.
            guard body["error"]?.string == "conflict", let rev = int(body["rev"]) else {
                throw ServerSyncError(status: 409, code: body["code"]?.string, data: body)
            }
            return .conflict(rev: rev, state: body["state"]?.object ?? [:], body: body)
        default:
            throw ServerSyncError(status: response.statusCode, code: body["code"]?.string, data: body,
                                  retryAfter: parseRetryAfter(body: body, response: response))
        }
    }

    private static func int(_ value: JSONValue?) -> Int? {
        guard let number = value?.number, number.rounded() == number else { return nil }
        return Int(number)
    }

    private static func parseRetryAfter(body: [String: JSONValue], response: HTTPURLResponse) -> Int? {
        guard response.statusCode == 429 else { return nil }
        if let seconds = int(body["retryAfter"]), seconds > 0 { return seconds }
        if let raw = response.value(forHTTPHeaderField: "Retry-After"), let seconds = Int(raw), seconds > 0 { return seconds }
        return 60
    }

    // MARK: Auth

    /// Cookie-first auth on the web; a paired phone sends the identical signed value as a Bearer
    /// token. The token is memory-only here: never written into state, never persisted. Refuse
    /// any control character (CR/LF included) and an oversized value so a token cannot inject a
    /// header line or smuggle a NUL/other byte into a header field.
    public static func bearerHeaders(token: String) -> [String: String] {
        guard !token.isEmpty, token.count <= 16_384,
              token.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else { return [:] }
        return ["Authorization": "Bearer " + token, "Content-Type": contentType]
    }

    // MARK: Push with 409 merge/retry

    /// On each 409 the local state is merged with the server's document and the retry is made
    /// conditional on that 409's rev (and the document's _wid when present). At most maxRetries
    /// conflicts are retried; a third conflict, or any other error (401/429/…), ends in .owed with
    /// the whole 409 body attached. Never a false success. Cancellation propagates unchanged.
    public static func push(
        state: [String: JSONValue], baseRev: Int?, baseWid: String?,
        transport: any SyncTransport,
        merge: @Sendable ([String: JSONValue], [String: JSONValue]) -> [String: JSONValue]
    ) async throws -> PushOutcome {
        var current = state, rev = baseRev, wid = baseWid, attempts = 0
        while true {
            // Cancellation must not depend on the transport being cancellation-aware: a cancelled
            // task must never turn a canned reply into .saved (a false success).
            try Task.checkCancellation()
            let body = try requestBody(state: current, baseRev: rev, baseWid: wid, stamped: true)
            let (data, response) = try await transport.data(for: putRequest(body: body))
            try Task.checkCancellation()
            let result: SyncResult
            do { result = try parseResponse(data, response) }
            catch let error as ServerSyncError { return .owed(error, attempts: attempts) }
            switch result {
            case .saved(_, _, let newRev, let newWid):
                return .saved(rev: newRev, wid: newWid, state: current, attempts: attempts)
            case .conflict(let conflictRev, let remote, let conflictBody):
                attempts += 1
                if attempts > maxRetries {
                    return .owed(ServerSyncError(status: 409, code: "conflict", data: conflictBody,
                                                  message: GymLocalization.string("数据仍有冲突，本次未写入。")), attempts: attempts)
                }
                current = merge(current, remote)
                rev = conflictRev
                wid = remote["_wid"]?.string
                try Task.checkCancellation()
            }
        }
    }

    /// Pins method, content type and PUT timeout. The transport sets its own redacted base URL on
    /// the request (this core never invents a host); the path is /api/data.
    public static func putRequest(body: Data) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://localhost/api/data")!)
        request.httpMethod = "PUT"; request.httpBody = body
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(contentType, forHTTPHeaderField: "Accept")
        request.timeoutInterval = putTimeout
        return request
    }
}

// MARK: - Typed shapes for the two non-sync routes

/// POST /api/pair/redeem. No session: the one-shot code is the credential. The reply carries the
/// same signed token a cookie would, plus the session user.
public struct PairRedeem: Sendable {
    public struct Request: Sendable {
        public let code: String
        public init(code: String) { self.code = code }
        public func body() throws -> Data { try JSONEncoder().encode(JSONValue.object(["code": .string(code)])) }
    }
    public struct Response: Sendable {
        public let token: String
        public let user: [String: JSONValue]
        public init(_ value: JSONValue) throws {
            guard let object = value.object, let token = object["token"]?.string, !token.isEmpty,
                  let user = object["user"]?.object, user["id"]?.string != nil else {
                throw ServerSyncError(status: 200, data: value.object ?? [:], message: GymLocalization.string("服务器返回的配对数据无效。"))
            }
            self.token = token; self.user = user
        }
    }
}

/// POST /api/coach/pending/resolve. Records which proposed changes were kept and clears the
/// proposal; accepted changes are applied to the client's own state and synced separately. `ok` in
/// the reply is the only evidence the decision was recorded.
public struct CoachResolve: Sendable {
    public struct Request: Sendable {
        public let accepted: [String], rejected: [String], dismissed: Bool
        public init(accepted: [String] = [], rejected: [String] = [], dismissed: Bool = false) {
            self.accepted = accepted; self.rejected = rejected; self.dismissed = dismissed
        }
        public func body() throws -> Data {
            try JSONEncoder().encode(JSONValue.object([
                "accepted": .array(accepted.map { .string($0) }),
                "rejected": .array(rejected.map { .string($0) }),
                "dismissed": .bool(dismissed),
            ]))
        }
    }
    public struct Response: Sendable {
        public let ok: Bool
        public init(_ value: JSONValue) throws {
            guard let ok = value.object?["ok"]?.bool else {
                throw ServerSyncError(status: 200, data: value.object ?? [:], message: GymLocalization.string("服务器返回的处理结果无效。"))
            }
            self.ok = ok
        }
    }
}
