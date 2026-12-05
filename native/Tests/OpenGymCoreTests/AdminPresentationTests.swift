import Testing
@testable import OpenGymCore
struct AdminPresentationTests {
    let user:[String:JSONValue]=["id":.string("u"),"name":.string("Fixture"),"admin":.bool(false),"owner":.bool(false),"disabled":.bool(false)]
    @Test func userIdentityAndRolesCannotBeInvented()throws{let rows=try AdminUser.list(.object(["users":.array([.object(user)])]));#expect(rows[0].name=="Fixture");#expect(!rows[0].admin);#expect(throws:OpenGymServiceError.self){try AdminUser.list(.object([:]))};#expect(throws:OpenGymServiceError.self){try AdminUser(["id":.string("u"),"name":.string("bad")])}}
    @Test func corruptHistoricalRowsDoNotBlankAccount()throws{let detail=try AdminUserDetail(.object(["user":.object(user),"workouts":.array([.null,.object(["id":.string("w"),"entries":.array([])])]),"routines":.array([]),"bodyweight":.array([])]));#expect(detail.workouts.count==1);#expect(detail.skippedWorkouts==1)}
    @Test func invitesDistinguishUsedAndUnused()throws{let rows=try AdminInvite.list(.object(["invites":.array([.object(["code":.string("A")]),.object(["code":.string("B"),"usedBy":.string("u"),"usedByName":.string("Fixture")])])]));#expect(!rows[0].used);#expect(rows[1].used);#expect(rows[1].usedByName=="Fixture")}
    @Test func auditKeepsUnknownEventAndCursor()throws{let page=try AdminAuditPage(.object(["events":.array([.object(["id":.number(44),"ev":.string("future.event"),"ok":.bool(false),"name":.string("Fixture")])]),"nextBefore":.number(44),"total":.number(1)]));#expect(page.events[0].title=="future.event");#expect(page.nextBefore==44);#expect(!page.events[0].ok);#expect(!page.events[0].personMissing)
        let base:[String:JSONValue] = ["id":.number(45),"ev":.string("future.event"),"ok":.bool(true)]
        #expect(try AdminAuditEvent(base).personMissing)
        var named=base;named["name"] = .string("未知调用者")
        #expect(try !AdminAuditEvent(named).personMissing)
        #expect(try AdminAuditEvent(named).person == "未知调用者")
    }
    @Test func coachCardUsesServerTruthNotLocalDefaults()throws{let response:JSONValue = .object(["provider":.string("compatible"),"enabled":.bool(false),"providers":.array([.object(["id":.string("compatible"),"label":.string("Local gateway"),"baseUrl":.bool(true)])]),"runtime":.object(["ok":.bool(false),"error":.string("fixture unavailable")]),"auth":.object(["state":.string("unreadable")]),"jobsToday":.number(3)]);let value=try AdminCoachSnapshot(response);#expect(!value.enabled);#expect(value.runtimeOK==false);#expect(value.authState=="unreadable");#expect(value.jobsToday==3)}
}

extension AdminPresentationTests {
    @Test func mutationsRequireExplicitAcknowledgementAndCompleteRecoveryCode()throws {
        #expect(throws:OpenGymServiceError.self){try AdminMutationReceipt(.object([:]))}
        #expect(throws:OpenGymServiceError.self){try AdminMutationReceipt(.object(["ok":.bool(false)]))}
        #expect(throws:OpenGymServiceError.self){try AdminMutationReceipt(.object(["ok":.bool(true)]),requiresOneTimeCode:true)}
        let receipt=try AdminMutationReceipt(.object(["ok":.bool(true),"code":.string("fixture"),"name":.string("User"),"expires":.number(1800000000000)]),requiresOneTimeCode:true)
        #expect(receipt.code=="fixture")
    }
}

extension AdminPresentationTests {
    @Test func modelListRejectsPartialOrDuplicateResults()throws {
        #expect(try AdminCoachSnapshot.modelList(.object(["ok":.bool(true),"models":.array([.string("a")])]))==["a"])
        #expect(throws:OpenGymServiceError.self){try AdminCoachSnapshot.modelList(.object(["ok":.bool(true),"models":.array([.string("a"),.number(1)])]))}
        #expect(throws:OpenGymServiceError.self){try AdminCoachSnapshot.modelList(.object(["ok":.bool(true),"models":.array([.string("a"),.string("a")])]))}
    }
}
