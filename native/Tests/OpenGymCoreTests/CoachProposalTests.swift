// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore

// MARK: - fixtures

private func ex(_ id: String, _ fields: [String: JSONValue] = [:]) -> JSONValue {
    var o: [String: JSONValue] = ["id": .string(id), "sets": .number(3), "reps": .number(10)]
    for (k, v) in fields { o[k] = v }
    return .object(o)
}
private func routine(_ id: String, ex l: [JSONValue], _ fields: [String: JSONValue] = [:]) -> JSONValue {
    var o: [String: JSONValue] = ["id": .string(id), "name": .string("R " + id), "ex": .array(l)]
    for (k, v) in fields { o[k] = v }
    return .object(o)
}
/// A state with two routines, a week, a queue, settings and the consent/provider namespace.
private func baseState() -> [String: JSONValue] {
    [
        "routines": .array([
            routine("r1", ex: [ex("e1"), ex("e2")]),
            routine("r2", ex: [ex("e3")], ["prog": .string("linear")]),
        ]),
        "week": .object(["1": .array([.string("r1")]), "3": .array([.string("r2")])]),
        "queue": .object(["ids": .array([.string("r1"), .string("r2")])]),
        "settings": .object(["unit": .string("kg"), "future": .string("keep")]),
        "workouts": .array([.object(["id": .string("w1"), "d": .string("2026-01-01")])]),
        "coach": .object([
            "consent": .object(["agreedAt": .number(1000), "version": .number(2), "provider": .string("anthropic")]),
            "provider": .string("anthropic"),
            "unknownCoach": .bool(true),
            "chat": .array([.object(["role": .string("user")])]),
        ]),
        "unknownTop": .number(7),
    ]
}

private func change(_ id: String, _ type: String, _ target: [String: JSONValue], _ after: JSONValue,
                    before: JSONValue? = nil, why: String = "证据：训练记录") -> JSONValue {
    var o: [String: JSONValue] = [
        "id": .string(id), "type": .string(type), "target": .object(target),
        "after": after, "why": .string(why),
    ]
    if let before { o["before"] = before }
    return .object(o)
}
private func proposal(_ id: String, _ changes: [JSONValue]) -> [String: JSONValue] {
    ["id": .string(id), "kind": .string("review"), "changes": .array(changes)]
}
private func rid(_ t: String = "r1") -> [String: JSONValue] { ["routineId": .string(t)] }
private func erid(r: String = "r1", e: String = "e1") -> [String: JSONValue] {
    ["routineId": .string(r), "exId": .string(e)]
}
private func routines(_ s: [String: JSONValue]) -> [[String: JSONValue]] {
    (s["routines"]?.array ?? []).compactMap(\.object)
}
private func exs(_ s: [String: JSONValue], _ rid: String) -> [[String: JSONValue]] {
    guard let r = routines(s).first(where: { $0["id"]?.string == rid }) else { return [] }
    return (r["ex"]?.array ?? []).compactMap(\.object)
}

// MARK: - the closed list and field paths

struct CoachProposalTests {
    @Test func closedListHasExactly18ValidatedTypes() {
        let expected: [String] = [
            "add-exercise", "remove-exercise", "swap-exercise",
            "sets", "reps", "repsMin", "repsMax", "sec", "cardio",
            "reorder", "superset",
            "routine-prog", "exercise-prog", "inc",
            "add-routine", "remove-routine", "rename-routine",
            "week",
        ]
        #expect(CoachProposal.changeTypes == expected)
        #expect(Set(CoachProposal.fieldPaths.keys) == Set(expected))
        #expect(CoachProposal.fieldPaths["sets"] == "routines[].ex[].sets")
        #expect(CoachProposal.fieldPaths["week"] == "week[]")
        #expect(CoachProposal.fieldPaths["routine-prog"] == "routines[].prog")
        #expect(CoachProposal.fieldPaths["rename-routine"] == "routines[].name")
    }

    @Test func resolveBodyIsExactWireShape() {
        let b = CoachProposal.resolveBody(accepted: ["c1", "c2"], rejected: ["c3"], dismissed: false)
        #expect(b["accepted"] == .array([.string("c1"), .string("c2")]))
        #expect(b["rejected"] == .array([.string("c3")]))
        #expect(b["dismissed"] == .bool(false))
        #expect(Set(b.keys) == Set(["accepted", "rejected", "dismissed"]))
        let d = CoachProposal.resolveBody(accepted: [], rejected: [], dismissed: true)
        #expect(d["dismissed"] == .bool(true))
        #expect(d["accepted"] == .array([]))
    }


    // MARK: - all accepted

    @Test func allAcceptedAppliesEveryScalarAndResolveListsAllIds() throws {
        let s = baseState()
        let p = proposal("p-all", [
            change("a", "sets", erid(), .number(5), before: .number(3)),
            change("b", "reps", erid(), .number(12), before: .number(10)),
            change("c", "repsMin", erid(), .number(8), before: nil),
            change("d", "inc", erid(), .number(2.5), before: nil),
            change("e", "exercise-prog", erid(), .string("double"), before: nil),
            change("f", "routine-prog", rid(), .string("greyskull"), before: .string("linear")),
            change("g", "rename-routine", rid(), .string("New R1"), before: .string("R r1")),
            change("h", "week", ["weekday": .number(2)], .string("r2"), before: .null),
            change("i", "sec", erid(e: "e2"), .number(60), before: nil),
            change("j", "cardio", erid(e: "e2"), .object(["min": .number(30), "speed": .number(9)]), before: nil),
            change("k", "repsMax", erid(e: "e2"), .number(15), before: nil),
        ])
        let out = try CoachProposal.apply(p, accepted: Set(p["changes"]!.array!.compactMap { $0.object?["id"]?.string }), state: s)
        #expect(out.applied.count == 11)
        #expect(out.rejected.isEmpty)
        #expect(out.stale.isEmpty)
        let e1 = exs(out.state, "r1").first { $0["id"]?.string == "e1" }!
        #expect(e1["sets"] == .number(5))
        #expect(e1["reps"] == .number(12))
        #expect(e1["repsMin"] == .number(8))
        #expect(e1["inc"] == .number(2.5))
        #expect(e1["prog"] == .string("double"))
        let r1 = routines(out.state).first { $0["id"]?.string == "r1" }!
        #expect(r1["prog"] == .string("greyskull"))
        #expect(r1["name"] == .string("New R1"))
        #expect(out.state["week"]?.object?["2"] == .array([.string("r2")]))
        let e2 = exs(out.state, "r1").first { $0["id"]?.string == "e2" }!
        #expect(e2["sec"] == .number(60))
        #expect(e2["min"] == .number(30))
        #expect(e2["speed"] == .number(9))
        #expect(e2["repsMax"] == .number(15))
        #expect(out.resolve["accepted"]?.array?.count == 11)
        #expect(out.resolve["rejected"] == .array([]))
        #expect(out.resolve["dismissed"] == .bool(false))
    }

    @Test func allAcceptedStructuralTypes() throws {
        let s = baseState()
        // reorder is validated against the ORIGINAL list, so apply it in its own proposal
        let onlyReorder = proposal("p-reorder", [change("ro", "reorder", rid(), .array([.string("e2"), .string("e1")]))])
        let ro = try CoachProposal.apply(onlyReorder, accepted: ["ro"], state: s)
        #expect(exs(ro.state, "r1").map { $0["id"]?.string } == ["e2", "e1"])

        let add = proposal("p-add", [change("ad", "add-exercise", rid(), .object(["id": .string("e9"), "mode": .string("cardio"), "min": .number(25)]))])
        let ao = try CoachProposal.apply(add, accepted: ["ad"], state: s)
        #expect(exs(ao.state, "r1").count == 3)
        #expect(exs(ao.state, "r1").last?["min"] == .number(25))
        #expect(exs(ao.state, "r1").last?["speed"] == .number(8))

        let sw = proposal("p-swap", [change("sw", "swap-exercise", erid(e: "e2"), .object(["id": .string("e7"), "sets": .number(4)]))])
        let so = try CoachProposal.apply(sw, accepted: ["sw"], state: s)
        let e2 = exs(so.state, "r1").first { $0["id"]?.string == "e7" }!
        #expect(e2["sets"] == .number(4))
        #expect(e2["reps"] == .number(10))  // old prescription kept
        #expect(so.state["routines"] != s["routines"])
    }

    @Test func addAndRemoveRoutineAndSuperset() throws {
        let s = baseState()
        let add = proposal("p-addr", [change("ar", "add-routine", [:], .object([
            "name": .string("Push"), "prog": .string("linear"),
            "ex": .array([.object(["id": .string("x1"), "mode": .string("time"), "sec": .number(45)])]),
        ]))])
        let ao = try CoachProposal.apply(add, accepted: ["ar"], state: s)
        #expect(routines(ao.state).count == 3)
        #expect(routines(ao.state).last?["ex"]?.array?.first?.object?["sec"] == .number(45))

        let ss = proposal("p-ss", [change("ss", "superset", erid(), .object(["link": .bool(true), "with": .string("e2")]))])
        let sso = try CoachProposal.apply(ss, accepted: ["ss"], state: s)
        let tagged = exs(sso.state, "r1").filter { $0["sg"]?.string != nil }
        #expect(tagged.count == 2)
        #expect(tagged[0]["sg"] == tagged[1]["sg"])

        let rm = proposal("p-rmr", [change("rm", "remove-routine", rid("r2"), .null)])
        let ro = try CoachProposal.apply(rm, accepted: ["rm"], state: s)
        #expect(routines(ro.state).count == 1)
        #expect(ro.state["week"]?.object?["3"] == nil)  // weekday cleared
    }

    // MARK: - mixed decisions, per-proposal accept / reject / dismiss

    @Test func mixedAcceptRejectWritesOnlyAcceptedAndResolvesBothLists() throws {
        let s = baseState()
        let p = proposal("p-mixed", [
            change("a", "sets", erid(), .number(5), before: .number(3)),
            change("b", "reps", erid(e: "e2"), .number(20), before: nil),
            change("c", "repsMax", erid(), .number(15), before: nil),
        ])
        let out = try CoachProposal.apply(p, accepted: ["a", "c"], rejected: ["b"], state: s)
        #expect(out.applied == ["a", "c"])
        #expect(out.rejected == ["b"])
        #expect(exs(out.state, "r1").first { $0["id"]?.string == "e1" }?["sets"] == .number(5))
        #expect(exs(out.state, "r1").first { $0["id"]?.string == "e2" }?["reps"] == .number(10)) // b not applied
        #expect(out.resolve["accepted"] == .array([.string("a"), .string("c")]))
        #expect(out.resolve["rejected"] == .array([.string("b")]))
        #expect(out.resolve["dismissed"] == .bool(false))
    }

    @Test func dismissedWritesNothingToPlanButResolvesEverythingAsRejected() throws {
        let s = baseState()
        let p = proposal("p-dismiss", [change("a", "sets", erid(), .number(5), before: .number(3))])
        let out = try CoachProposal.apply(p, accepted: [], dismissed: true, state: s)
        #expect(out.applied.isEmpty)
        #expect(out.rejected == ["a"])
        #expect(out.state["routines"] == s["routines"])
        #expect(out.state["week"] == s["week"])
        #expect(out.state["coach"] == s["coach"])
        #expect(out.resolve["dismissed"] == .bool(true))
        #expect(out.resolve["accepted"] == .array([]))
        #expect(out.resolve["rejected"] == .array([.string("a")]))
    }

    @Test func unmentionedChangesAreRejectedByDefaultAndStaleNeverApplied() throws {
        let s = baseState()
        let p = proposal("p-stale", [
            change("a", "sets", erid(), .number(5), before: .number(3)),
            change("b", "reps", erid(e: "e2"), .number(20), before: .number(999)), // stale: live is 10
        ])
        let out = try CoachProposal.apply(p, accepted: ["a", "b"], state: s)
        #expect(out.applied == ["a"])        // b is stale, never written
        #expect(out.stale == ["b"])
        #expect(out.rejected == ["b"])
        #expect(exs(out.state, "r1").first { $0["id"]?.string == "e2" }?["reps"] == .number(10))
        #expect(out.resolve["accepted"] == .array([.string("a")]))
        #expect(out.resolve["rejected"] == .array([.string("b")]))
    }

    @Test func conflictingOrUnknownDecisionIdsAreRefused() throws {
        let s = baseState()
        let p = proposal("p-conf", [change("a", "sets", erid(), .number(5), before: .number(3))])
        #expect(throws: GymError.self) { try CoachProposal.apply(p, accepted: ["nope"], state: s) }
        #expect(throws: GymError.self) { try CoachProposal.apply(p, accepted: ["a"], rejected: ["a"], state: s) }
        #expect(throws: GymError.self) { try CoachProposal.apply(p, accepted: [], rejected: ["ghost"], state: s) }
    }


    // MARK: - malformed / unsupported proposals

    @Test func malformedTypesAndShapesAreRefused() throws {
        let s = baseState()
        let bad: [[String: JSONValue]] = [
            proposal("m1", [change("x", "delete-everything", rid(), .null)]),
            ["id": .string("m2"), "changes": .string("nope")],
            ["id": .string("m3")],
            ["id": .string("m4"), "changes": .array([.string("x")])],
            proposal("m5", [.object(["id": .string("x"), "type": .string("sets"), "target": .object(erid()), "after": .number(5)])]),
            proposal("m6", [change("x", "sets", erid(), .number(99))]),
            proposal("m7", [change("x", "reps", erid(), .number(0))]),
            proposal("m8", [change("x", "sec", erid(), .number(1))]),
            proposal("m9", [change("x", "inc", erid(), .number(51))]),
            proposal("m10", [change("x", "routine-prog", rid(), .string("magic"))]),
            proposal("m11", [change("x", "cardio", erid(), .object(["min": .number(999)]))]),
            proposal("m12", [change("x", "sets", erid(r: "ghost"), .number(5))]),
            proposal("m13", [change("x", "sets", erid(e: "ghost"), .number(5))]),
            proposal("m14", [change("x", "sets", erid(), .number(5)), change("x", "reps", erid(), .number(8))]),
            proposal("m15", [change("x", "week", ["weekday": .number(9)], .string("r1"))]),
            proposal("m16", [change("x", "week", ["weekday": .number(2)], .string("ghost"))]),
            proposal("m17", [change("x", "reorder", rid(), .array([.string("e1")]))]),
            proposal("m18", [change("x", "superset", erid(), .object(["link": .bool(true), "with": .string("e1")]))]),
            proposal("m19", [change("x", "add-exercise", rid(), .object(["id": .string("e1")]))]),
            proposal("m20", [change("x", "add-exercise", rid(), .object([:]))]),
        ]
        for p in bad {
            let ids = Set((p["changes"]?.array ?? []).compactMap { $0.object?["id"]?.string })
            #expect(throws: GymError.self) {
                try CoachProposal.apply(p, accepted: ids, state: s)
            }
        }
    }

    @Test func failurePartWayThroughDiscardsEveryEarlierChange() throws {
        let s = baseState()
        let p = proposal("p-partial", [
            change("a", "sets", erid(), .number(5), before: .number(3)),
            change("b", "remove-routine", rid("r1"), .null),
            change("c", "reps", erid(), .number(20), before: nil),
        ])
        #expect(throws: (any Error).self) { try CoachProposal.apply(p, accepted: ["a", "b", "c"], state: s) }
        let ok = try CoachProposal.apply(proposal("p-ok", [change("a", "sets", erid(), .number(5), before: .number(3))]), accepted: ["a"], state: s)
        #expect(exs(ok.state, "r1").first { $0["id"]?.string == "e1" }?["sets"] == .number(5))
    }

    @Test func originalStateValueIsNeverMutated() throws {
        let s = baseState()
        let before = s
        _ = try CoachProposal.apply(proposal("p", [change("a", "sets", erid(), .number(5), before: .number(3))]), accepted: ["a"], state: s)
        #expect(s == before)
    }

    @Test func applyingTheSameProposalTwiceIsANoopTheSecondTime() throws {
        let s = baseState()
        let p = proposal("p-idem", [change("a", "sets", erid(), .number(5), before: .number(3))])
        let first = try CoachProposal.apply(p, accepted: ["a"], state: s)
        #expect(first.applied == ["a"])
        let second = try CoachProposal.apply(p, accepted: ["a"], state: first.state)
        #expect(second.applied.isEmpty)
        #expect(second.state == first.state)
        #expect(exs(second.state, "r1").first { $0["id"]?.string == "e1" }?["sets"] == .number(5))
        #expect(second.resolve["accepted"] == .array([]))
    }

    @Test func distinctProposalsWithSameChangeIdsAreIndependent() throws {
        let s = baseState()
        let first = try CoachProposal.apply(
            proposal("p1", [change("a", "sets", erid(), .number(5), before: .number(3))]),
            accepted: ["a"], state: s)
        // A distinct proposal, computed against the NEW plan (before = 5), is still applicable.
        let second = try CoachProposal.apply(
            proposal("p2", [change("a", "sets", erid(), .number(7), before: .number(5))]),
            accepted: ["a"], state: first.state)
        #expect(second.applied == ["a"])
        #expect(exs(second.state, "r1").first { $0["id"]?.string == "e1" }?["sets"] == .number(7))
    }

    @Test func rollbackRestoresExactPriorPlanAndKeepsHistory() throws {
        let s = baseState()
        let p = proposal("p-undo", [
            change("a", "sets", erid(), .number(5), before: .number(3)),
            change("b", "routine-prog", rid(), .string("greyskull"), before: .string("linear")),
            change("c", "week", ["weekday": .number(2)], .string("r2"), before: .null),
        ])
        let out = try CoachProposal.apply(p, accepted: ["a", "b", "c"], state: s)
        #expect(out.state["routines"] != s["routines"])
        #expect(out.state["week"] != s["week"])
        let restored = CoachProposal.rollback(out.undo, state: out.state)
        #expect(restored["routines"] == s["routines"])
        #expect(restored["week"] == s["week"])
        #expect(restored["queue"] == s["queue"])
        #expect(restored["settings"] == s["settings"])
        #expect(restored["workouts"] == s["workouts"])
        #expect(restored["unknownTop"] == s["unknownTop"])
        #expect(out.undo["routines"] == s["routines"])
        #expect(out.undo["week"] == s["week"])
        #expect(CoachUndo(data: out.undo).restore(out.state) == restored)
    }

    @Test func rollbackRestoresCoachNamespaceWithoutTouchingConsentOrProvider() throws {
        let s = baseState()
        var changed = s
        var coach = changed["coach"]!.object!
        coach["consent"] = .object(["agreedAt": .number(9999), "version": .number(2), "provider": .string("openai")])
        coach["provider"] = .string("openai")
        changed["coach"] = .object(coach)
        let p = proposal("p-undo2", [change("a", "sets", erid(), .number(5), before: .number(3))])
        let out = try CoachProposal.apply(p, accepted: ["a"], state: changed)
        let restored = CoachProposal.rollback(out.undo, state: out.state)
        #expect(restored["coach"]?.object?["provider"] == .string("openai"))
        #expect(restored["coach"]?.object?["consent"]?.object?["agreedAt"] == .number(9999))
        #expect(restored["coach"]?.object?["unknownCoach"] == .bool(true))
        let again = try CoachProposal.apply(p, accepted: ["a"], state: restored)
        #expect(again.applied == ["a"])
    }

    @Test func rollbackNeverClobbersConsentChangedAfterApply() throws {
        let s = baseState()
        let p = proposal("p-consent", [change("a", "sets", erid(), .number(5), before: .number(3))])
        let out = try CoachProposal.apply(p, accepted: ["a"], state: s)
        // The user withdraws / changes consent after the proposal was applied.
        var later = out.state
        var coach = later["coach"]!.object!
        coach["consent"] = .object(["agreedAt": .number(7777), "version": .number(3)])
        coach["provider"] = .string("gemini")
        later["coach"] = .object(coach)
        let restored = CoachProposal.rollback(out.undo, state: later)
        #expect(restored["coach"]?.object?["consent"]?.object?["agreedAt"] == .number(7777))
        #expect(restored["coach"]?.object?["provider"] == .string("gemini"))
        #expect(restored["routines"] == s["routines"])   // plan still rolled back
    }

    @Test func applyPreservesUnknownFieldsAndNeverWritesConsentOrProvider() throws {
        let s = baseState()
        let p = proposal("p-preserve", [change("a", "sets", erid(), .number(5), before: .number(3))])
        let out = try CoachProposal.apply(p, accepted: ["a"], state: s)
        #expect(out.state["unknownTop"] == s["unknownTop"])
        #expect(out.state["workouts"] == s["workouts"])
        #expect(out.state["queue"] == s["queue"])
        #expect(out.state["settings"] == s["settings"])
        let coach = out.state["coach"]!.object!
        let beforeCoach = s["coach"]!.object!
        #expect(coach["consent"] == beforeCoach["consent"])
        #expect(coach["provider"] == beforeCoach["provider"])
        #expect(coach["unknownCoach"] == beforeCoach["unknownCoach"])
        #expect(coach["chat"] == beforeCoach["chat"])
        #expect(coach["snapshots"]?.array?.count == 1)
        #expect(coach["appliedProposals"]?.array == [.string("id:p-preserve")])
    }

    /// The UI stores one undo snapshot per applied card and calls rollback on a later state.
    /// A mixed accept/reject must restore every plan field exactly, keep workouts recorded
    /// after the apply, and be idempotent when called twice; re-applying after undo must work.
    @Test func mixedAcceptRejectRollbackIsExactIdempotentAndKeepsLaterWorkouts() throws {
        let s = baseState()
        let p = proposal("p-mixed-undo", [
            change("a", "sets", erid(), .number(5), before: .number(3)),
            change("b", "reps", erid(e: "e2"), .number(20), before: nil),
            change("c", "routine-prog", rid(), .string("greyskull"), before: .string("linear")),
        ])
        let out = try CoachProposal.apply(p, accepted: ["a", "c"], rejected: ["b"], state: s)
        #expect(out.applied == ["a", "c"])
        #expect(out.rejected == ["b"])
        #expect(out.resolve["accepted"] == .array([.string("a"), .string("c")]))
        #expect(out.resolve["rejected"] == .array([.string("b")]))

        // A workout finished after the apply. History is not a writable plan key, so revert
        // must leave it untouched while the plan keys go back to their exact prior values.
        var later = out.state
        var workouts = later["workouts"]?.array ?? []
        workouts.append(.object(["id": .string("w2"), "d": .string("2026-02-01")]))
        later["workouts"] = .array(workouts)

        let once = CoachProposal.rollback(out.undo, state: later)
        #expect(once["routines"] == s["routines"])
        #expect(once["week"] == s["week"])
        #expect(once["queue"] == s["queue"])
        #expect(once["settings"] == s["settings"])
        #expect(once["coach"] == s["coach"])   // ledger + snapshots dropped, consent kept
        #expect(once["workouts"] == later["workouts"])     // history is never rolled back
        #expect(once["workouts"]?.array?.count == 2)
        #expect(once["unknownTop"] == s["unknownTop"])

        // Rolling back a second time with the same snapshot changes nothing further.
        let twice = CoachProposal.rollback(out.undo, state: once)
        #expect(twice == once)

        // The proposal can be applied again after the revert (no stale idempotence ledger).
        let reapplied = try CoachProposal.apply(p, accepted: ["a", "c"], rejected: ["b"], state: once)
        #expect(reapplied.applied == ["a", "c"])
        #expect(exs(reapplied.state, "r1").first { $0["id"]?.string == "e1" }?["sets"] == .number(5))
        #expect(reapplied.state["workouts"] == later["workouts"])
    }

    @Test func snapshotKeepsAtMostThreeEntriesLikeUpstream() throws {
        var s = baseState()
        var i = 0
        while i < 5 {
            i += 1
            let p = proposal("p-\(i)", [change("a", "sets", erid(), .number(Double(4 + i)))])
            s = (try CoachProposal.apply(p, accepted: ["a"], state: s)).state
        }
        let snap = s["coach"]?.object?["snapshots"]?.array ?? []
        #expect(snap.count == 3)
    }
}
