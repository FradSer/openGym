// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore

struct DeviceLinkRouteTests {
    @Test func exactUpstreamOriginSubpathAndCode() throws {
        let route = try DeviceLinkRoute.parse("https://Gym.Example/opengym/?link=ABCD-EFGH-JKLM")
        #expect(route.server == "https://gym.example/opengym/")
        #expect(route.code == "ABCD-EFGH-JKLM")
        #expect(!route.server.contains("link"))
        let typed = try DeviceLinkRoute.parse("https://gym.example:8443/?link=abcd%20efgh%20jklm")
        #expect(typed.server == "https://gym.example:8443/")
        #expect(typed.code == route.code)
        #expect(try DeviceLinkRoute.parse(URL(string: "https://gym.example?link=ABCDEFGHJKLM")!).code == route.code)
    }
    @Test func rejectsCredentialsAndAmbiguousURLRoutes() {
        let suffix = "?link=ABCD-EFGH-JKLM"
        for prefix in ["http://gym.example/", "file:///tmp/", "opengym://gym/", "https://name:secret@gym.example/", "https://gym.example/a/../", "https://gym.example/%2e%2e/", "https://gym.example/a%2fb/", "https://gym.example//", "https://gym..example/", "https://gym.example:99999/"] {
            #expect(throws: DeviceLinkRouteError.self) { try DeviceLinkRoute.parse(prefix + suffix) }
        }
        for url in ["https://gym.example/?link=ABCD-EFGH-JKLM#fragment", "https://gym.example/?link=ABCD-EFGH-JKLM&link=ABCD-EFGH-JKLM", "https://gym.example/?link=ABCD-EFGH-JKLM&server=https://evil.example", "https://gym.example/?code=ABCD-EFGH-JKLM", " https://gym.example/?link=ABCD-EFGH-JKLM", "https://gym.example/?link=ABCD-EFGH-JKLM\n"] {
            #expect(throws: DeviceLinkRouteError.self) { try DeviceLinkRoute.parse(url) }
        }
    }
    @Test func rejectsMalformedCodesWithoutGuessing() {
        for code in ["", "ABCD-EFGH-JKL", "ABCD-EFGH-JKLMN", "ABCD-EFGH-IJKL", "ABCD-EFGH-0KLM", "ABCD-EFGH-JKLM%00", "%2520ABCD-EFGH-JKLM", "ABCD+EFGH+JKLM", "ABCD_EFGH_JKLM"] {
            #expect(throws: DeviceLinkRouteError.self) { try DeviceLinkRoute.parse("https://gym.example/?link=" + code) }
        }
        #expect(throws: DeviceLinkRouteError.self) { try DeviceLinkRoute.parse("https://gym.example/" + String(repeating: "a", count: 2050) + "?link=ABCD-EFGH-JKLM") }
    }
}
