// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore

struct PasskeyContractsTests {
    func options(registration: Bool = false) -> JSONValue {
        var options: [String: JSONValue] = ["challenge": .string(PasskeyChallenge.encodeBase64URL(Data(repeating: 42, count: 32))), "rpId": .string("gym.example"), "userVerification": .string("preferred")]
        if registration {
            options["rp"] = .object(["id": .string("gym.example")])
            options["user"] = .object(["id": .string("dXNlcg"), "name": .string("Fixture")])
            options["pubKeyCredParams"] = .array([.object(["type": .string("public-key"), "alg": .number(-7)])])
            options["excludeCredentials"] = .array([.object(["type": .string("public-key"), "id": .string("aWQ")])])
        }
        return .object(["cid": .string("fixture-challenge"), "options": .object(options)])
    }
    @Test func strictBase64URLRoundTripsAndRejectsAmbiguity() throws {
        let bytes = Data([0, 255, 254, 128, 1])
        #expect(try PasskeyChallenge.decodeBase64URL(PasskeyChallenge.encodeBase64URL(bytes)) == bytes)
        // "", "A" and "aWQ=" hit the empty, %4==1 and charset guards; "Zh" fails the round-trip.
        for bad in ["", "A", "aWQ=", "Zh"] {
            #expect(throws: PasskeyContractError.self) { try PasskeyChallenge.decodeBase64URL(bad) }
        }
    }
    @Test func onlyPinnedRPAndFreshChallengesAccepted() throws {
        let time = Date(timeIntervalSince1970: 1000)
        let parsed = try PasskeyChallenge(response: options(), server: "https://gym.example", registration: false, now: time)
        #expect(parsed.challenge.count == 32)
        try parsed.checkFresh(now: time.addingTimeInterval(239))
        #expect(throws: PasskeyContractError.self) { try parsed.checkFresh(now: time.addingTimeInterval(240)) }
        #expect(throws: PasskeyContractError.self) { try parsed.checkFresh(now: time.addingTimeInterval(-1)) }
        #expect(throws: PasskeyContractError.self) { try PasskeyChallenge(response: options(), server: "https://evil.example", registration: false) }
        #expect(throws: PasskeyContractError.self) { try PasskeyChallenge(response: options(), server: "http://gym.example", registration: false) }
    }
    @Test func registrationPreservesUserAndExclusions() throws {
        let parsed = try PasskeyChallenge(response: options(registration: true), server: "https://gym.example", registration: true)
        #expect(parsed.userID == Data("user".utf8)); #expect(parsed.username == "Fixture")
        #expect(parsed.excludedIDs == [Data("id".utf8)])
        #expect(throws: PasskeyContractError.self) { try parsed.checkPlatformSupport() }
        var root = options(registration: true).object!; var o = root["options"]!.object!
        o["attestation"] = .string("enterprise"); root["options"] = .object(o)
        #expect(throws: PasskeyContractError.self) { try PasskeyChallenge(response: .object(root), server: "https://gym.example", registration: true) }
    }
    @Test func malformedOptionsNeverSilentlyBecomeDefaults() throws {
        for key in ["extensions", "authenticatorSelection"] {
            var root = options().object!; var o = root["options"]!.object!; o[key] = .string("wrong-shape"); root["options"] = .object(o)
            #expect(throws: PasskeyContractError.self) { try PasskeyChallenge(response: .object(root), server: "https://gym.example", registration: false) }
        }
        try PasskeyChallenge(response: options(), server: "https://gym.example", registration: false).checkPlatformSupport()
    }
    @Test func assertionMatchesUpstreamCredentialWireShape() throws {
        let encoded = try PasskeyChallenge.credential(id: Data("id".utf8), clientData: Data("client".utf8), authenticatorData: Data("auth".utf8), signature: Data("sig".utf8), userHandle: nil)
        #expect(encoded.object?["id"] == .string("aWQ")); #expect(encoded.object?["rawId"] == .string("aWQ"))
        #expect(encoded.object?["response"]?.object?["userHandle"] == .null)
        #expect(encoded.object?["response"]?.object?["signature"] == .string("c2ln"))
        #expect(encoded.object?["clientExtensionResults"] == .object([:]))
    }
    @Test func registrationCannotFabricateMissingAttestation() throws {
        #expect(throws: PasskeyContractError.self) { try PasskeyChallenge.credential(id: Data([1]), clientData: Data([2])) }
        let encoded = try PasskeyChallenge.credential(id: Data([1]), clientData: Data([2]), attestation: Data([3]))
        #expect(encoded.object?["response"]?.object?["transports"] == .array([.string("internal")]))
    }
    @Test func passkeyListRequiresStableUniqueIDs() throws {
        let response: JSONValue = .object(["passkeys": .array([.object(["id": .string("one"), "name": .string("Phone"), "created": .string("2026-10-31")])])])
        #expect(try AccountPasskey.list(response).first?.name == "Phone")
        #expect(throws: PasskeyContractError.self) { try AccountPasskey.list(.object([:])) }
        #expect(throws: PasskeyContractError.self) { try AccountPasskey.list(.object(["passkeys": .array([.object(["id": .string("x")]), .object(["id": .string("x")])])])) }
    }
    @Test func accountMutationNeedsExplicitAcknowledgement() throws {
        for path in ["/api/logout", "/api/account/delete", "/api/account/email", "/api/login/verify", "/api/pair/create", "/api/account/passkeys/verify"] {
            #expect(throws: PasskeyContractError.self) { try AccountResponseContract.validate(.object([:]), path: path) }
        }
        try AccountResponseContract.validate(.object(["ok": .bool(true)]), path: "/api/logout")
        try AccountResponseContract.validate(.object(["ok": .bool(true), "passkeys": .array([])]), path: "/api/account/passkeys?id=x")
        #expect(throws: PasskeyContractError.self) { try AccountResponseContract.validate(.object(["user": .object(["id": .string("")])]), path: "/api/login/verify") }
        #expect(throws: PasskeyContractError.self) { try AccountResponseContract.validate(.object(["user": .object(["id": .string("x")])]), path: "/api/pair/redeem") }
    }
}
