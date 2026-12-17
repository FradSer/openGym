import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import OpenGymCore

// Canned (Data, HTTPURLResponse) pairs, no URLSession. The actor keeps the call log and the
// response queue safe under Swift 6 concurrency; every request's body is recorded for exact
// JSON assertions. The stub ignores cancellation on purpose: push itself must refuse to turn
// its canned 200 into .saved when the surrounding task is already cancelled.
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
    init(_ queue: [StubResponse]) { self.queue = queue }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !queue.isEmpty else { throw URLError(.badServerResponse) }
        return queue.removeFirst().pair()
    }
}

private func response(_ status: Int, _ body: String, _ headers: [String: String] = [:]) -> StubResponse {
    StubResponse(status: status, body: body, headers: headers)
}

@Suite struct ServerSyncTests {
    // The exact PUT /api/data envelope; nil baseRev/baseWid are omitted, stamped is always present.
    @Test func requestBodyOmitsNilBaseButAlwaysStamps() throws {
        let data = try ServerSync.requestBody(state: ["x": .number(1)], baseRev: nil, baseWid: nil, stamped: false)
        let object = try JSONDecoder().decode(JSONValue.self, from: data).object ?? [:]
        #expect(Set(object.keys) == Set(["state", "stamped"]))
        #expect(object["stamped"] == .bool(false))
    }

    @Test func parseResponseSavesConflictsAndRefusesForeignBodies() throws {
        let saved = response(200, #"{"ok":true,"ts":1700.5,"rev":9,"wid":"abc"}"#).pair()
        guard case .saved(let ok, let ts, let rev, let wid) = try ServerSync.parseResponse(saved.0, saved.1) else {
            Issue.record("expected .saved"); return
        }
        #expect(ok == true); #expect(ts == 1700.5); #expect(rev == 9); #expect(wid == "abc")
        let conflict = response(409, #"{"error":"conflict","rev":12,"state":{"workouts":[],"_wid":"w2"},"hint":"keep" }"#).pair()
        guard case .conflict(let conflictRev, let state, let body) = try ServerSync.parseResponse(conflict.0, conflict.1) else {
            Issue.record("expected .conflict"); return
        }
        #expect(conflictRev == 12); #expect(state["_wid"] == .string("w2"))
        #expect(body["error"] == .string("conflict")); #expect(body["hint"] == .string("keep"))
        // A 200 that is not openGym's shape (a proxy's login page), a 409 from another route, a
        // proxy's HTML page and a truncated 409 must never parse — a fake document would be
        // merged and retried against baseRev 0.
        for foreign in [(200, #"<html>login proxy</html>"#), (409, #"{"error":"name-taken","code":"name-taken"}"#),
                        (409, "<html>proxy</html>"), (409, #"{"error":"conflict","state":{}}"#)] {
            let pair = response(foreign.0, foreign.1).pair()
            #expect(throws: ServerSyncError.self) { try ServerSync.parseResponse(pair.0, pair.1) }
        }
    }

    @Test func parseResponseUniformErrorsCarryCodeAndRetryAfter() throws {
        let unauth = response(401, #"{"error":"not signed in","code":"unauthorized"}"#).pair()
        let e = try #require(throws: ServerSyncError.self) { try ServerSync.parseResponse(unauth.0, unauth.1) }
        #expect(e.status == 401); #expect(e.code == "unauthorized")
        #expect(e.data["error"] == .string("not signed in")); #expect(e.retryAfter == nil)
        let body429 = response(429, #"{"error":"too many","code":"locked","retryAfter":30}"#).pair()
        let locked = try #require(throws: ServerSyncError.self) { try ServerSync.parseResponse(body429.0, body429.1) }
        #expect(locked.status == 429); #expect(locked.code == "locked"); #expect(locked.retryAfter == 30)
        let header429 = response(429, #"{"error":"slow down","code":"locked"}"#, ["Retry-After": "45"]).pair()
        let slow = try #require(throws: ServerSyncError.self) { try ServerSync.parseResponse(header429.0, header429.1) }
        #expect(slow.retryAfter == 45)
    }

    @Test func pushMergesOnConflictAndRetriesAgainstThatRevision() async throws {
        let conflict = response(409, #"{"error":"conflict","rev":41,"state":{"workouts":["remote"],"_wid":"w7"}}"#)
        let saved = response(200, #"{"ok":true,"ts":1,"rev":42,"wid":"w8"}"#)
        let transport = StubTransport([conflict, saved])
        // The merge closure is @Sendable, so it stays pure: it folds the server document's _wid
        // into the result, which the recorded retry body then proves it received.
        let outcome = try await ServerSync.push(state: [:], baseRev: 40, baseWid: "w6", transport: transport) { mine, theirs in
            var out = mine
            out["edited"] = .number(2)
            out["sawWid"] = theirs["_wid"] ?? .null
            return out
        }
        let requests = await transport.requests
        #expect(requests.count == 2)
        let first = try JSONDecoder().decode(JSONValue.self, from: requests[0].httpBody!).object ?? [:]
        #expect(first["baseRev"] == .number(40)); #expect(first["baseWid"] == .string("w6"))
        let second = try JSONDecoder().decode(JSONValue.self, from: requests[1].httpBody!).object ?? [:]
        #expect(second["baseRev"] == .number(41)); #expect(second["baseWid"] == .string("w7"))
        #expect(second["stamped"] == .bool(true))
        #expect(second["state"]?.object?["edited"] == .number(2))
        #expect(second["state"]?.object?["sawWid"] == .string("w7"))
        guard case .saved(let rev, let wid, _, let attempts) = outcome else { Issue.record("expected .saved"); return }
        #expect(rev == 42); #expect(wid == "w8"); #expect(attempts == 1)
    }

    @Test func pushRetriesTwoConflictsThenSavesAndOwesOnTheThird() async throws {
        let conflict = response(409, #"{"error":"conflict","rev":5,"state":{"workouts":[],"_wid":"w"},"marker":"full"}"#)
        let saved = response(200, #"{"ok":true,"rev":6,"wid":"w9"}"#)
        let two = StubTransport([conflict, conflict, saved])
        let outcome = try await ServerSync.push(state: ["x": .number(1)], baseRev: 4, baseWid: nil, transport: two) { mine, _ in mine }
        #expect(await two.requests.count == 3)
        guard case .saved(_, _, _, let attempts) = outcome else { Issue.record("expected .saved"); return }
        #expect(attempts == 2)
        let third = StubTransport([conflict, conflict, conflict, conflict])
        let owed = try await ServerSync.push(state: ["x": .number(1)], baseRev: 4, baseWid: nil, transport: third) { mine, _ in mine }
        #expect(await third.requests.count == 3)
        guard case .owed(let error, let owedAttempts) = owed else { Issue.record("expected .owed"); return }
        #expect(owedAttempts == 3); #expect(error.status == 409); #expect(error.code == "conflict")
        #expect(error.data["marker"] == .string("full"))
        #expect(error.data["state"]?.object?["_wid"] == .string("w"))
    }

    @Test func pushNonConflictErrorIsOwedImmediately() async throws {
        let transport = StubTransport([response(429, #"{"error":"slow","code":"locked","retryAfter":60}"#)])
        let outcome = try await ServerSync.push(state: ["x": .number(1)], baseRev: nil, baseWid: nil, transport: transport) { mine, _ in mine }
        #expect(await transport.requests.count == 1)
        guard case .owed(let error, let attempts) = outcome else { Issue.record("expected .owed"); return }
        #expect(attempts == 0); #expect(error.status == 429); #expect(error.retryAfter == 60)
    }

    @Test func cancelledPushNeverReportsSaved() async throws {
        // The stub ignores cancellation: push must rethrow itself, not turn the canned 200 into
        // .saved or a swallowed .owed.
        let transport = StubTransport([response(200, #"{"ok":true,"rev":1,"wid":"w"}"#)])
        let task = Task {
            try await ServerSync.push(state: ["x": .number(1)], baseRev: nil, baseWid: nil, transport: transport) { mine, _ in mine }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func bearerHeadersAreExactAndRejectEveryControlCharacter() {
        let headers = ServerSync.bearerHeaders(token: "signed.value")
        #expect(headers == ["Authorization": "Bearer signed.value", "Content-Type": "application/json"])
        #expect(!headers.values.contains(where: { $0.contains("token") }))
        for bad in ["", "a\nX-Extra: 1", "a\rX-Extra: 1", "abc\u{0}def", "abc\u{7f}def"] {
            #expect(ServerSync.bearerHeaders(token: bad) == [:])
        }
    }

    @Test func guardRejectsUnsafeURLs() throws {
        #expect(try ServerSync.guardURL(URL(string: "https://example.invalid/opengym/api/data")!).absoluteString
                == "https://example.invalid/opengym/api/data")
        // HTTPS is required except on loopback, which self-hosting documents as the exception.
        #expect(try ServerSync.guardURL(URL(string: "http://localhost:3000/api/data")!).host == "localhost")
        for bad in ["http://example.invalid/api/data", "https://a:b@example.invalid/api/data",
                    "https://example.invalid/api/data?x=1", "https://example.invalid/api/../data"] {
            #expect(throws: ServerSyncError.self) { try ServerSync.guardURL(URL(string: bad)!) }
        }
    }

    @Test func coachResolveTypedShapes() throws {
        let resolveBody = try CoachResolve.Request(accepted: ["c1"], rejected: ["c2"], dismissed: false).body()
        #expect(try JSONDecoder().decode(JSONValue.self, from: resolveBody) == .object([
            "accepted": .array([.string("c1")]), "rejected": .array([.string("c2")]), "dismissed": .bool(false),
        ]))
        #expect(try CoachResolve.Response(.object(["ok": .bool(true)])).ok == true)
        #expect(throws: ServerSyncError.self) { try CoachResolve.Response(.object(["ok": .string("yes")])) }
    }
}
