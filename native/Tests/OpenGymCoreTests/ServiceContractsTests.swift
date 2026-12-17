import Foundation
import Testing
@testable import OpenGymCore

struct ServiceContractsTests {
    @Test func requestsUsePinnedOriginAndKnownRoute() throws {
        let session=try OpenGymServiceSession(server:"https://example.invalid/opengym/",bearerToken:"fixture-token")
        let request=try session.request(path:"/api/admin/user?id=user%26other")
        #expect(request.url?.absoluteString == "https://example.invalid/opengym/api/admin/user?id=user%26other")
        #expect(request.value(forHTTPHeaderField:"Authorization") == "Bearer fixture-token")
        #expect(request.httpMethod == "GET")
    }
    @Test func passwordPayloadIsEncodedNotInterpolated() throws {
        let session=try OpenGymServiceSession(server:"https://example.invalid")
        let request=try session.request(path:"/api/login/password",method:"POST",body:["name":.string("A"),"password":.string("quote\"newline\n")])
        #expect(try JSONDecoder().decode(JSONValue.self,from:request.httpBody!).object?["password"] == .string("quote\"newline\n"))
        #expect(request.value(forHTTPHeaderField:"Authorization") == nil)
    }
    @Test func insecureOrAmbiguousServersRefused() {
        for server in ["http://example.invalid","https://a:b@example.invalid","https://example.invalid?a=1","https://example.invalid#x"] {
            #expect(throws:OpenGymServiceError.self) {try OpenGymServiceSession(server:server)}
        }
    }
    @Test func unknownAndCrossOriginRoutesRefused() throws {
        let session=try OpenGymServiceSession(server:"https://example.invalid")
        for path in ["https://other.invalid/api/config","//other.invalid/api/config","/api/delete-all","/api/../config"] {
            #expect(throws:OpenGymServiceError.self){try session.request(path:path)}
        }
        #expect(throws:OpenGymServiceError.self){try session.request(path:"/api/admin/users",method:"DELETE")}
    }
    @Test func fixtureResponsesCannotTurnFailureIntoSuccess() throws {
        let fixture=Data(#"{"user":{"id":"fixture","admin":false}}"#.utf8)
        #expect(try OpenGymServiceSession.decodeResponse(fixture,status:200).object?["user"]?.object?["id"]?.string == "fixture")
        #expect(throws:OpenGymServiceError.self){try OpenGymServiceSession.decodeResponse(fixture,status:401)}
        #expect(throws:OpenGymServiceError.self){try OpenGymServiceSession.decodeResponse(Data("<html>proxy</html>".utf8),status:200)}
    }
    @Test func credentialHeaderInjectionRefused() throws {
        let session=try OpenGymServiceSession(server:"https://example.invalid",bearerToken:"token\nX-Extra: 1")
        #expect(throws:OpenGymServiceError.self){try session.request(path:"/api/config")}
    }
    /// The read-back a push does before PUT is a bodyless GET with the 30 s deadline; the full
    /// PUT carries JSON with the 60 s one.
    @Test func dataGetAndPutUseUpstreamLimits() throws {
        let session=try OpenGymServiceSession(server:"https://example.invalid")
        let rev=try session.request(path:"/api/data/rev")
        #expect(rev.httpMethod == "GET")
        #expect(rev.httpBody == nil)
        #expect(rev.value(forHTTPHeaderField:"Content-Type") == nil)
        #expect(rev.timeoutInterval == 30)
        // A real document is larger than the 1 MiB default body limit; PUT /api/data allows 5 MiB.
        let large = String(repeating: "x", count: 2 * 1024 * 1024)
        let body: [String: JSONValue] = ["state": .object(["unit": .string("kg"), "note": .string(large)]), "stamped": .bool(true)]
        let push=try session.request(path:"/api/data",method:"PUT",body:body)
        #expect(push.httpMethod == "PUT")
        #expect(push.timeoutInterval == 60)
        #expect(push.value(forHTTPHeaderField:"Content-Type") == "application/json")
        #expect(try JSONDecoder().decode(JSONValue.self,from:push.httpBody!).object?["state"]?.object?["unit"] == .string("kg"))
    }
    @Test func pairingRequiresIdentityAndSecretsAreRedacted() throws {
        let good:JSONValue = .object(["token":.string("fixture"),"user":.object(["id":.string("u")])])
        #expect(try OpenGymServiceSession.pairing(from:good).token == "fixture")
        #expect(OpenGymServiceSession.redacted(good).object?["token"]?.string != "fixture")
        #expect(throws:OpenGymServiceError.self){try OpenGymServiceSession.pairing(from:.object(["token":.string("fixture")]))}
    }
    /// `ServerSync.requestBody` is the last gate before the PUT: the exact envelope, and a state
    /// stripped of the in-progress session, the native rest timer and every pairing credential.
    @Test func requestBodyStripsActiveTimerAndCredentialsIntoTheExactEnvelope() throws {
        let state: [String: JSONValue] = [
            "unit": .string("kg"),
            "workouts": .array([]),
            "active": .object(["id": .string("in-progress")]),
            "nativeSetTimer": .number(1_700_000_000_000),
            "token": .string("fixture-token"),
            "password": .string("fixture-secret"),
            "authorization": .string("Bearer fixture"),
            "secret": .string("fixture"),
            "access_token": .string("fixture"),
            "refresh_token": .string("fixture"),
        ]
        let data = try ServerSync.requestBody(state: state, baseRev: 7, baseWid: "wid-1", stamped: true)
        let object = try JSONDecoder().decode(JSONValue.self, from: data).object ?? [:]
        #expect(Set(object.keys) == Set(["state", "baseRev", "baseWid", "stamped"]))
        #expect(object["baseRev"] == .number(7))
        #expect(object["baseWid"] == .string("wid-1"))
        #expect(object["stamped"] == .bool(true))
        let clean = object["state"]?.object ?? [:]
        // `active` is nulled (the server ignores it) and the timer key removed entirely.
        #expect(clean["active"] == .null)
        #expect(clean["nativeSetTimer"] == nil)
        for key in ["token", "password", "authorization", "secret", "access_token", "refresh_token"] {
            #expect(clean[key] == nil, "credential \(key) rode into the synced state")
        }
        // Untouched own fields survive.
        #expect(clean["unit"] == .string("kg"))
        #expect(clean["workouts"] == .array([]))
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("fixture"))
        #expect(!text.contains("in-progress"))
    }
}
