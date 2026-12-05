import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import OpenGymCore

// Canned (Data, HTTPURLResponse) pairs, no URLSession. The actor keeps the call log and the
// response queue safe under Swift 6 concurrency; every request's body is recorded for exact
// JSON assertions.
private struct StubResponse: Sendable {
    let status: Int
    let body: String
    let headers: [String: String]
    func pair() -> (Data, HTTPURLResponse) {
        let url = URL(string: "https://example.invalid/api/data")!
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (Data(body.utf8), response)
    }
}

private actor StubTransport: SyncTransport {
    private var queue: [StubResponse]
    private(set) var requests: [URLRequest] = []
    private(set) var cancellations = 0
    init(_ queue: [StubResponse]) { self.queue = queue }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        requests.append(request)
        guard !queue.isEmpty else { throw URLError(.badServerResponse) }
        return queue.removeFirst().pair()
    }
    func snapshot() -> ([URLRequest], Int) { (requests, queue.count) }
}

// A transport that deliberately ignores task cancellation. push must still refuse to turn its
// canned 200 into .saved when the surrounding task is already cancelled.
private actor NaiveTransport: SyncTransport {
    private var queue: [StubResponse]
    init(_ queue: [StubResponse]) { self.queue = queue }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard !queue.isEmpty else { throw URLError(.badServerResponse) }
        return queue.removeFirst().pair()
    }
}

private func response(_ status: Int, _ body: String, _ headers: [String: String] = [:]) -> StubResponse {
    StubResponse(status: status, body: body, headers: headers)
}

private func bodyObject(_ request: URLRequest) throws -> [String: JSONValue] {
    guard let data = request.httpBody, let object = try JSONDecoder().decode(JSONValue.self, from: data).object else {
        throw TestFailure("request body is not a JSON object")
    }
    return object
}

private struct TestFailure: Error { let message: String; init(_ m: String) { message = m } }

@Suite struct ServerSyncTests {
    @Test func requestBodyHasExactEnvelopeKeysAndNeverCarriesACredential() throws {
        let state: [String: JSONValue] = [
            "workouts": .array([]),
            "token": .string("fixture-token"),
            "password": .string("fixture-secret"),
            "authorization": .string("Bearer fixture"),
        ]
        let data = try ServerSync.requestBody(state: state, baseRev: 7, baseWid: "wid-1", stamped: true)
        let object = try JSONDecoder().decode(JSONValue.self, from: data).object ?? [:]
        #expect(Set(object.keys) == Set(["state", "baseRev", "baseWid", "stamped"]))
        #expect(object["baseRev"] == .number(7))
        #expect(object["baseWid"] == .string("wid-1"))
        #expect(object["stamped"] == .bool(true))
        let stateObject = object["state"]?.object ?? [:]
        #expect(stateObject["workouts"] == .array([]))
        #expect(stateObject["token"] == nil)
        #expect(stateObject["password"] == nil)
        #expect(stateObject["authorization"] == nil)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("fixture-token"))
        #expect(!text.contains("fixture-secret"))
        #expect(!text.contains("Bearer fixture"))
    }

    @Test func requestBodyOmitsNilBaseButAlwaysStamps() throws {
        let data = try ServerSync.requestBody(state: ["x": .number(1)], baseRev: nil, baseWid: nil, stamped: false)
        let object = try JSONDecoder().decode(JSONValue.self, from: data).object ?? [:]
        #expect(Set(object.keys) == Set(["state", "stamped"]))
        #expect(object["stamped"] == .bool(false))
    }

    @Test func parseResponse200IsSavedWithExactFields() throws {
        let pair = response(200, #"{"ok":true,"ts":1700.5,"rev":9,"wid":"abc"}"#).pair()
        guard case .saved(let ok, let ts, let rev, let wid) = try ServerSync.parseResponse(pair.0, pair.1) else {
            Issue.record("expected .saved"); return
        }
        #expect(ok == true); #expect(ts == 1700.5); #expect(rev == 9); #expect(wid == "abc")
    }

    @Test func parseResponse409IsConflictWithServerDocumentAndWholeBody() throws {
        let pair = response(409, #"{"error":"conflict","rev":12,"state":{"workouts":[],"_wid":"w2"},"hint":"keep" }"#).pair()
        guard case .conflict(let rev, let state, let body) = try ServerSync.parseResponse(pair.0, pair.1) else {
            Issue.record("expected .conflict"); return
        }
        #expect(rev == 12)
        #expect(state["_wid"] == .string("w2"))
        #expect(body["error"] == .string("conflict"))
        #expect(body["hint"] == .string("keep"))
    }

    @Test func parseResponse200WithoutOpenGymShapeIsAnErrorNotSuccess() {
        let pair = response(200, #"<html>login proxy</html>"#).pair()
        #expect(throws: ServerSyncError.self) { try ServerSync.parseResponse(pair.0, pair.1) }
    }

    @Test func parseResponseUniformErrorsCarryCodeAndRetryAfter() throws {
        let unauth = response(401, #"{"error":"not signed in"}"#).pair()
        do { _ = try ServerSync.parseResponse(unauth.0, unauth.1); Issue.record("expected throw") }
        catch let e as ServerSyncError { #expect(e.status == 401); #expect(e.data["error"] == .string("not signed in")) }
        let body429 = response(429, #"{"error":"too many","code":"locked","retryAfter":30}"#).pair()
        do { _ = try ServerSync.parseResponse(body429.0, body429.1); Issue.record("expected throw") }
        catch let e as ServerSyncError {
            #expect(e.status == 429); #expect(e.code == "locked"); #expect(e.retryAfter == 30)
        }
        let header429 = response(429, #"{"error":"slow down","code":"locked"}"#, ["Retry-After": "45"]).pair()
        do { _ = try ServerSync.parseResponse(header429.0, header429.1); Issue.record("expected throw") }
        catch let e as ServerSyncError { #expect(e.retryAfter == 45) }
        let other = response(503, #"{"error":"state unreadable","code":"busy"}"#).pair()
        do { _ = try ServerSync.parseResponse(other.0, other.1); Issue.record("expected throw") }
        catch let e as ServerSyncError { #expect(e.status == 503); #expect(e.code == "busy"); #expect(e.retryAfter == nil) }
    }

    @Test func pushMergesOnConflictAndRetriesAgainstThatRevision() async throws {
        let local: [String: JSONValue] = ["workouts": .array([.string("local")]), "edited": .number(1)]
        let conflict = response(409, #"{"error":"conflict","rev":41,"state":{"workouts":["remote"],"_wid":"w7"}}"#)
        let saved = response(200, #"{"ok":true,"ts":1,"rev":42,"wid":"w8"}"#)
        let transport = StubTransport([conflict, saved])
        // The merge closure is @Sendable, so it stays pure: it folds the server document's _wid
        // into the result, which the recorded retry body then proves it received.
        let outcome = try await ServerSync.push(state: local, baseRev: 40, baseWid: "w6", transport: transport) { mine, theirs in
            var out = mine
            out["edited"] = .number(2)
            out["sawWid"] = theirs["_wid"] ?? .null
            return out
        }
        let (requests, remaining) = await transport.snapshot()
        #expect(remaining == 0)
        #expect(requests.count == 2)
        let first = try bodyObject(requests[0])
        #expect(first["baseRev"] == .number(40)); #expect(first["baseWid"] == .string("w6"))
        let second = try bodyObject(requests[1])
        #expect(second["baseRev"] == .number(41)); #expect(second["baseWid"] == .string("w7"))
        #expect(second["stamped"] == .bool(true))
        #expect(second["state"]?.object?["edited"] == .number(2))
        #expect(second["state"]?.object?["sawWid"] == .string("w7"))
        guard case .saved(let rev, let wid, _, let attempts) = outcome else { Issue.record("expected .saved"); return }
        #expect(rev == 42); #expect(wid == "w8"); #expect(attempts == 1)
    }

    @Test func pushRetriesAtMostTwoConflictsThenSaves() async throws {
        let conflict = response(409, #"{"error":"conflict","rev":5,"state":{"workouts":[],"_wid":"w"}}"#)
        let saved = response(200, #"{"ok":true,"rev":6,"wid":"w9"}"#)
        let transport = StubTransport([conflict, conflict, saved])
        let outcome = try await ServerSync.push(state: ["x": .number(1)], baseRev: 4, baseWid: nil, transport: transport) { mine, _ in mine }
        let (requests, _) = await transport.snapshot()
        #expect(requests.count == 3)
        guard case .saved(_, _, _, let attempts) = outcome else { Issue.record("expected .saved"); return }
        #expect(attempts == 2)
    }

    @Test func pushThirdConflictIsOwedWithNoFalseSuccessAndWholeBody() async throws {
        let conflict = response(409, #"{"error":"conflict","rev":5,"state":{"workouts":[],"_wid":"w"},"marker":"full"}"#)
        let transport = StubTransport([conflict, conflict, conflict, conflict])
        let outcome = try await ServerSync.push(state: ["x": .number(1)], baseRev: 4, baseWid: nil, transport: transport) { mine, _ in mine }
        let (requests, _) = await transport.snapshot()
        #expect(requests.count == 3)
        guard case .owed(let error, let attempts) = outcome else { Issue.record("expected .owed"); return }
        #expect(attempts == 3)
        #expect(error.status == 409); #expect(error.code == "conflict")
        #expect(error.data["marker"] == .string("full"))
        #expect(error.data["state"]?.object?["_wid"] == .string("w"))
    }

    @Test func pushNonConflictErrorIsOwedImmediately() async throws {
        let transport = StubTransport([response(429, #"{"error":"slow","code":"locked","retryAfter":60}"#)])
        let outcome = try await ServerSync.push(state: ["x": .number(1)], baseRev: nil, baseWid: nil, transport: transport) { mine, _ in mine }
        let (requests, _) = await transport.snapshot()
        #expect(requests.count == 1)
        guard case .owed(let error, let attempts) = outcome else { Issue.record("expected .owed"); return }
        #expect(attempts == 0); #expect(error.status == 429); #expect(error.retryAfter == 60)
    }

    @Test func cancellationNeverBecomesSuccess() async throws {
        // A transport that is already cancelled throws before answering; push must rethrow, not
        // convert the missing answer into .saved or a swallowed .owed.
        let transport = StubTransport([response(200, #"{"ok":true,"rev":1,"wid":"w"}"#)])
        let task = Task {
            try await ServerSync.push(state: ["x": .number(1)], baseRev: nil, baseWid: nil, transport: transport) { mine, _ in mine }
        }
        task.cancel()
        do { _ = try await task.value; Issue.record("expected cancellation to propagate") }
        catch is CancellationError { /* correct: no false success */ }
        catch { Issue.record("unexpected error \(error)") }
    }

    @Test func bearerHeadersAreExactAndRejectInjection() {
        let headers = ServerSync.bearerHeaders(token: "signed.value")
        #expect(headers == ["Authorization": "Bearer signed.value", "Content-Type": "application/json"])
        #expect(!headers.values.contains(where: { $0.contains("token") }))
        #expect(ServerSync.bearerHeaders(token: "a\nX-Extra: 1") == [:])
        #expect(ServerSync.bearerHeaders(token: "") == [:])
    }

    @Test func redactStripsCredentialsAndGuardRejectsUnsafeURLs() throws {
        let withUser = URL(string: "https://user:secret@example.invalid/api/data?q=1#f")!
        let clean = ServerSync.redact(withUser)
        #expect(clean.absoluteString == "https://example.invalid/api/data")
        #expect(clean.user == nil)
        #expect(try ServerSync.guardURL(URL(string: "https://example.invalid/opengym/api/data")!).absoluteString
                == "https://example.invalid/opengym/api/data")
        // HTTPS is required except on loopback, which self-hosting documents as the exception.
        #expect(throws: ServerSyncError.self) { try ServerSync.guardURL(URL(string: "http://example.invalid/api/data")!) }
        #expect(try ServerSync.guardURL(URL(string: "http://localhost:3000/api/data")!).host == "localhost")
        #expect(try ServerSync.guardURL(URL(string: "http://127.0.0.1:3000/api/data")!).host == "127.0.0.1")
        #expect(throws: ServerSyncError.self) { try ServerSync.guardURL(URL(string: "https://a:b@example.invalid/api/data")!) }
        #expect(throws: ServerSyncError.self) { try ServerSync.guardURL(URL(string: "https://example.invalid/api/data?x=1")!) }
        #expect(throws: ServerSyncError.self) { try ServerSync.guardURL(URL(string: "https://example.invalid/api/../data")!) }
    }

    @Test func redirectsAreAllowedOnlyToTheSameOrigin() {
        let base = URL(string: "https://example.invalid/api/data")!
        #expect(ServerSync.allowsRedirect(from: base, to: URL(string: "https://example.invalid/api/data?retry=1")!))
        // A different host or port must not receive the Bearer token.
        #expect(!ServerSync.allowsRedirect(from: base, to: URL(string: "https://other.invalid/api/data")!))
        #expect(!ServerSync.allowsRedirect(from: base, to: URL(string: "https://example.invalid:8443/api/data")!))
        #expect(!ServerSync.allowsRedirect(from: base, to: URL(string: "http://example.invalid/api/data")!))
    }

    @Test func pairRedeemAndCoachResolveTypedShapes() throws {
        let redeemBody = try PairRedeem.Request(code: "K7WQ2MZP").body()
        #expect(try JSONDecoder().decode(JSONValue.self, from: redeemBody) == .object(["code": .string("K7WQ2MZP")]))
        let redeem = try PairRedeem.Response(.object(["token": .string("signed"), "user": .object(["id": .string("u1")])]))
        #expect(redeem.token == "signed"); #expect(redeem.user["id"] == .string("u1"))
        #expect(throws: ServerSyncError.self) { try PairRedeem.Response(.object(["user": .object(["id": .string("u1")])])) }
        let resolveBody = try CoachResolve.Request(accepted: ["c1"], rejected: ["c2"], dismissed: false).body()
        #expect(try JSONDecoder().decode(JSONValue.self, from: resolveBody) == .object([
            "accepted": .array([.string("c1")]), "rejected": .array([.string("c2")]), "dismissed": .bool(false),
        ]))
        #expect(try CoachResolve.Response(.object(["ok": .bool(true)])).ok == true)
        #expect(throws: ServerSyncError.self) { try CoachResolve.Response(.object(["ok": .string("yes")])) }
    }

    @Test func parseResponseRejectsNonConflict409AndHTML409() {
        // A 409 from a different route, or a proxy's HTML page, is not the server's document and
        // must never be merged and retried against baseRev 0.
        let other = response(409, #"{"error":"name-taken","code":"name-taken"}"#).pair()
        #expect(throws: ServerSyncError.self) { try ServerSync.parseResponse(other.0, other.1) }
        let html = response(409, "<html>proxy</html>").pair()
        #expect(throws: ServerSyncError.self) { try ServerSync.parseResponse(html.0, html.1) }
        let truncated = response(409, #"{"error":"conflict","state":{}}"#).pair()
        #expect(throws: ServerSyncError.self) { try ServerSync.parseResponse(truncated.0, truncated.1) }
    }

    @Test func bearerHeadersRejectAllControlCharacters() {
        #expect(ServerSync.bearerHeaders(token: "a\nX-Extra: 1") == [:])
        #expect(ServerSync.bearerHeaders(token: "a\rX-Extra: 1") == [:])
        #expect(ServerSync.bearerHeaders(token: "abc\u{0}def") == [:])
        #expect(ServerSync.bearerHeaders(token: "abc\u{7f}def") == [:])
        #expect(ServerSync.bearerHeaders(token: "signed.value")["Authorization"] == "Bearer signed.value")
    }

    @Test func cancelledPushWithNaiveTransportNeverReportsSaved() async throws {
        let transport = NaiveTransport([response(200, #"{"ok":true,"rev":1,"wid":"w"}"#)])
        let task = Task {
            try await ServerSync.push(state: ["x": .number(1)], baseRev: nil, baseWid: nil, transport: transport) { mine, _ in mine }
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("a cancelled push must not report .saved")
        } catch is CancellationError {
            // correct: cancellation is enforced by push itself, not delegated to the transport
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }
}

extension ServerSyncTests {
    @Test func requestBodyKeepsActiveWorkoutOffTheServer() throws {
        let state: [String: JSONValue] = [
            "unit": .string("kg"),
            "active": .object(["id": .string("in-progress"), "entries": .array([])]),
            "nativeSetTimer": .object(["id": .string("timer")]),
            "token": .string("must-not-sync")
        ]
        let body = try ServerSync.requestBody(state: state, baseRev: 7, baseWid: nil, stamped: true)
        let parsed = try JSONDecoder().decode(JSONValue.self, from: body).object
        let sent = parsed?["state"]?.object
        #expect(sent?["active"] == .null)
        #expect(sent?["nativeSetTimer"] == nil)
        #expect(sent?["token"] == nil)
        #expect(parsed?["baseRev"] == .number(7))
    }
}
