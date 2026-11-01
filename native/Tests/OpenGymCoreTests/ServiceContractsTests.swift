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
}

extension ServiceContractsTests {
    @Test func pairingRequiresIdentityAndSecretsAreRedacted() throws {
        let good:JSONValue = .object(["token":.string("fixture"),"user":.object(["id":.string("u")])])
        #expect(try OpenGymServiceSession.pairing(from:good).token == "fixture")
        #expect(OpenGymServiceSession.redacted(good).object?["token"]?.string != "fixture")
        #expect(throws:OpenGymServiceError.self){try OpenGymServiceSession.pairing(from:.object(["token":.string("fixture")]))}
    }
}
