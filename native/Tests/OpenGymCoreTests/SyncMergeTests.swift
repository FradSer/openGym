// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore

// Sync-merge port tests. Fixtures mirror frontend/src/lib/sync-merge.test.js and the parity and
// fuzz suites. Documents are [String: JSONValue], so helpers build them with literal dictionaries.

private typealias D = [String: JSONValue]

private func O(_ pairs: (String, JSONValue)...) -> JSONValue { .object(D(uniqueKeysWithValues: pairs)) }
private func A(_ xs: [JSONValue]) -> JSONValue { .array(xs) }
private func N(_ n: Double) -> JSONValue { .number(n) }
private func S(_ s: String) -> JSONValue { .string(s) }
private func doc(_ pairs: (String, JSONValue)...) -> D { D(uniqueKeysWithValues: pairs) }

private func workout(_ id: String, d: String = "2026-09-01", start: Double = 1, entries: [JSONValue] = []) -> JSONValue {
    O(("id", S(id)), ("d", S(d)), ("start", N(start)), ("entries", A(entries)))
}
private func routine(_ id: String, name: String? = nil, ex: [JSONValue] = []) -> JSONValue {
    let rows: [(String, JSONValue)] = [("id", S(id)), ("name", S(name ?? id)), ("ex", A(ex))]
    return .object(D(uniqueKeysWithValues: rows))
}
private func base(_ over: [(String, JSONValue)] = []) -> D {
    var d: D = ["unit": S("kg"), "restSec": N(90), "lang": S("en"), "week": O(("1", A([S("r1")]))),
                "dayPlan": O(), "workouts": A([]), "routines": A([]), "bodyweight": A([]),
                "customEx": A([]), "favEx": A([]), "exWeights": O(), "exNotes": O(),
                "barWeights": O(), "equipProfiles": A([]), "gymCards": A([]), "_ts": N(0)]
    for (k, v) in over { d[k] = v }
    return d
}
private func ids(_ v: JSONValue?) -> [String] {
    arrOf(v).compactMap { strOf(objOf($0)["id"]) }
}
private func arrOf(_ v: JSONValue?) -> [JSONValue] {
    guard let v, case .array(let a) = v else { return [] }
    return a
}
private func objOf(_ v: JSONValue?) -> D {
    guard let v, case .object(let d) = v else { return [:] }
    return d
}
private func strOf(_ v: JSONValue?) -> String? {
    guard let v, case .string(let s) = v else { return nil }
    return s
}
private func numOf(_ v: JSONValue?) -> Double {
    guard let v, case .number(let n) = v else { return 0 }
    return n
}

struct SyncMergeTests {
    // MARK: primitives

    @Test func newerOfPicksLaterTsFirstArgOnTie() {
        let a = doc(("_ts", N(5))), b = doc(("_ts", N(9)))
        #expect(SyncMerge.newerOf(a, b)?["_ts"] == N(9))
        #expect(SyncMerge.newerOf(b, a)?["_ts"] == N(9))
        #expect(SyncMerge.newerOf(a, a)?["_ts"] == N(5))
    }

    @Test func unionByIdKeepsNewerOrderDropsDupes() {
        let out = SyncMerge.unionById([routine("a", name: "A2"), routine("b"), routine("b")],
                                     [routine("c"), routine("a", name: "A1")])
        #expect(ids(A(out)) == ["a", "b", "c"])
        #expect(strOf(objOf(out[0])["name"]) == "A2")
    }

    @Test func unionByNeighboursInsertsOlderEntriesNextToNeighbour() {
        // A's older copy has pull and cond; B (newer) lacks pull. pull goes after push (its earlier
        // neighbour in the older list), not appended.
        let newer: [JSONValue] = [routine("push"), routine("leg"), routine("leg2")]
        let older: [JSONValue] = [routine("push"), routine("pull"), routine("leg"), routine("cond")]
        let out = SyncMerge.unionByNeighbours(newer, older)
        // Upstream inserts each missing older entry after its immediately preceding
        // older-list neighbour. `cond` follows `leg`, before the newer-only `leg2`.
        #expect(ids(A(out)) == ["push", "pull", "leg", "cond", "leg2"])
    }

    @Test func mergeBodyweightOnePerDayLaterEditWins() {
        let a: [JSONValue] = [O(("d", S("2026-09-02")), ("w", N(80)), ("t", N(5)))]
        let b: [JSONValue] = [O(("d", S("2026-09-01")), ("w", N(81)), ("t", N(1))),
                              O(("d", S("2026-09-02")), ("w", N(79)), ("t", N(9)))]
        let out = SyncMerge.mergeBodyweight(a, b)
        #expect(out.count == 2)
        #expect(strOf(objOf(out[0])["d"]) == "2026-09-01")
        #expect(numOf(objOf(out[1])["w"]) == 79)
    }

    @Test func mergeBodyweightTypedInBeatsHealthHubReading() {
        let hub: [JSONValue] = [O(("d", S("2026-09-01")), ("w", N(99)), ("t", N(999)), ("src", S("health")))]
        let typed: [JSONValue] = [O(("d", S("2026-09-01")), ("w", N(80)), ("t", N(1)))]
        let out = SyncMerge.mergeBodyweight(hub, typed)
        #expect(numOf(objOf(out[0])["w"]) == 80)
    }

    // MARK: mergeStates union & settings

    private func A1() -> D {
        var d = base()
        d["_ts"] = N(200); d["restSec"] = N(120)
        d["week"] = O(("1", A([S("rA")])))
        d["workouts"] = A([workout("w1"), workout("wA", d: "2026-09-03")])
        d["routines"] = A([routine("shared", name: "from A"), routine("onlyA")])
        d["bodyweight"] = A([O(("d", S("2026-09-01")), ("w", N(80)), ("t", N(10)))])
        d["customEx"] = A([O(("id", S("cA")), ("name", S("A ex")))])
        d["favEx"] = A([S("x"), S("y")])
        d["exWeights"] = O(("sq", O(("w", N(100)))), ("bp", O(("w", N(60)))))
        d["exNotes"] = O(("sq", S("A note")))
        d["barWeights"] = O(("sq", N(20)))
        d["gymCards"] = A([O(("id", S("g1")), ("value", S("1")))])
        d["_rev"] = N(7)
        return d
    }
    private func B1() -> D {
        var d = base()
        d["_ts"] = N(100); d["restSec"] = N(60)
        d["week"] = O(("1", A([S("rB")])))
        d["workouts"] = A([workout("w1"), workout("wB", d: "2026-09-02")])
        d["routines"] = A([routine("shared", name: "from B"), routine("onlyB")])
        d["bodyweight"] = A([O(("d", S("2026-09-01")), ("w", N(79)), ("t", N(20))),
                             O(("d", S("2026-08-30")), ("w", N(82)), ("t", N(1)))])
        d["customEx"] = A([O(("id", S("cB")), ("name", S("B ex")))])
        d["favEx"] = A([S("y"), S("z")])
        d["exWeights"] = O(("sq", O(("w", N(110)))), ("dl", O(("w", N(140)))))
        d["exNotes"] = O(("dl", S("B note")))
        d["barWeights"] = O(("dl", N(15)))
        d["gymCards"] = A([O(("id", S("g2")), ("value", S("2")))])
        d["_rev"] = N(8)
        return d
    }

    @Test func noEntityDisappearsIdsStayUnique() {
        let m = SyncMerge.mergeStates(A1(), B1())!
        #expect(Set(ids(m["workouts"])) == Set(["w1", "wA", "wB"]))
        #expect(Set(ids(m["routines"])) == Set(["onlyA", "onlyB", "shared"]))
        #expect(Set(ids(m["customEx"])) == Set(["cA", "cB"]))
        #expect(Set(ids(m["gymCards"])) == Set(["g1", "g2"]))
        #expect(arrOf(m["bodyweight"]).compactMap { strOf(objOf($0)["d"]) } == ["2026-08-30", "2026-09-01"])
        #expect(arrOf(m["favEx"]) == [S("x"), S("y"), S("z")])
        #expect(ids(m["workouts"]).count == 3)
    }

    @Test func newerCopyDecidesSettingsWeekAndSharedId() {
        let m = SyncMerge.mergeStates(A1(), B1())!
        #expect(numOf(m["restSec"]) == 120)
        #expect(objOf(m["week"])["1"] == A([S("rA")]))
        let shared = arrOf(m["routines"]).first { strOf(objOf($0)["id"]) == "shared" }
        #expect(strOf(objOf(shared)["name"]) == "from A")
        var a = A1(); a["_ts"] = N(50)
        let m2 = SyncMerge.mergeStates(B1(), a)!
        #expect(numOf(m2["restSec"]) == 60)
        let shared2 = arrOf(m2["routines"]).first { strOf(objOf($0)["id"]) == "shared" }
        #expect(strOf(objOf(shared2)["name"]) == "from B")
    }

    @Test func bodyweightExWeightsNotesAndBarUnion() {
        let m = SyncMerge.mergeStates(A1(), B1())!
        let day = arrOf(m["bodyweight"]).first { strOf(objOf($0)["d"]) == "2026-09-01" }
        #expect(numOf(objOf(day)["w"]) == 79)
        let ew = objOf(m["exWeights"])
        #expect(numOf(objOf(ew["sq"])["w"]) == 110)
        #expect(numOf(objOf(ew["bp"])["w"]) == 60)
        #expect(numOf(objOf(ew["dl"])["w"]) == 140)
        #expect(objOf(m["exNotes"]) == ["sq": S("A note"), "dl": S("B note")])
        #expect(objOf(m["barWeights"]) == ["sq": N(20), "dl": N(15)])
    }

    @Test func sortsWorkoutsByDayAndStartKeepsLaterTsDropsRevDoesNotTouchInputs() {
        let a = A1(), b = B1()
        let m = SyncMerge.mergeStates(a, b)!
        #expect(arrOf(m["workouts"]).compactMap { strOf(objOf($0)["d"]) } == ["2026-09-01", "2026-09-02", "2026-09-03"])
        #expect(numOf(m["_ts"]) == 200)
        #expect(m["_rev"] == nil)
        #expect(a == A1())
        #expect(b == B1())
        // JSONValue is a value type: mutating the merged document cannot touch an input.
        var mutable = m
        mutable["workouts"] = A([])
        #expect(a == A1())
    }

    @Test func dropsServerBookkeepingAndKeepsActive() {
        let a = base([("_ts", N(2)), ("_rev", N(9)), ("_wid", S("w")), ("_wids", A([S("x")])),
                      ("_unstamped", O()), ("_prior", O()), ("active", O(("id", S("live"))))])
        let m = SyncMerge.mergeStates(a, base([("_ts", N(1))]))!
        for k in ["_rev", "_wid", "_wids", "_unstamped", "_prior"] { #expect(m[k] == nil) }
        #expect(isMapObj(m["active"]))
    }
    private func isMapObj(_ v: JSONValue?) -> Bool {
        guard let v, case .object = v else { return false }; return true
    }

    @Test func toleratesMissingSideAndLists() {
        #expect(SyncMerge.mergeStates(A1(), nil) == A1())
        #expect(SyncMerge.mergeStates(nil, B1()) == B1())
        let sparse = doc(("_ts", N(5)), ("workouts", .null), ("routines", .null))
        let m = SyncMerge.mergeStates(sparse, doc(("_ts", N(1)), ("workouts", A([workout("w")]))))!
        #expect(ids(m["workouts"]) == ["w"])
        #expect(arrOf(m["bodyweight"]).isEmpty)
    }

    @Test func workoutWithoutIdKeptOnceByDayAndStart() {
        let legacy = O(("d", S("2026-09-01")), ("start", N(5)), ("entries", A([])))
        let m = SyncMerge.mergeStates(
            doc(("_ts", N(2)), ("workouts", A([legacy]))),
            doc(("_ts", N(1)), ("workouts", A([legacy, O(("d", S("2026-09-01")), ("start", N(6)), ("entries", A([])))]))))!
        #expect(arrOf(m["workouts"]).count == 2)
    }

    @Test func unknownFieldPreservedFromNewer() {
        let a = base([("_ts", N(2)), ("futureSetting", S("kept")), ("mystery", O(("x", N(1))))])
        let b = base([("_ts", N(1))])
        let m = SyncMerge.mergeStates(a, b)!
        #expect(m["futureSetting"] == S("kept"))
        #expect(m["mystery"] == O(("x", N(1))))
    }

    // MARK: commutativity / idempotence / associativity

    @Test func commutativeOnUnionFieldsAndIdempotent() {
        let ab = SyncMerge.mergeStates(A1(), B1())!, ba = SyncMerge.mergeStates(B1(), A1())!
        for f in ["workouts", "routines", "customEx", "gymCards"] {
            #expect(Set(ids(ab[f])) == Set(ids(ba[f])))
        }
        #expect(arrOf(ab["bodyweight"]) == arrOf(ba["bodyweight"]))
        #expect(objOf(ab["exWeights"]) == objOf(ba["exWeights"]))
        let again = SyncMerge.mergeStates(A1(), ab)!
        #expect(ids(again["workouts"]) == ids(ab["workouts"]))
        #expect(ids(again["routines"]) == ids(ab["routines"]))
        #expect(SyncMerge.mergeStates(A1(), A1())!["workouts"] == A(arrOf(A1()["workouts"])))
    }

    @Test func associativeOnRepresentativeFixtures() {
        let c = base([("_ts", N(400)), ("restSec", N(30)), ("routines", A([routine("onlyC")])),
                      ("customEx", A([O(("id", S("cC")), ("name", S("C ex")))])),
                      ("favEx", A([S("q")]))])
        let left = SyncMerge.mergeStates(SyncMerge.mergeStates(A1(), B1()), c)!
        let right = SyncMerge.mergeStates(A1(), SyncMerge.mergeStates(B1(), c)!)!
        for f in ["workouts", "routines", "customEx", "gymCards"] {
            #expect(Set(ids(left[f])) == Set(ids(right[f])))
        }
        #expect(Set(arrOf(left["favEx"]).map { "\($0)" }) == Set(arrOf(right["favEx"]).map { "\($0)" }))
    }

    // MARK: prefer

    @Test func preferKeepsPreferredSettingsAndPlan() {
        let server = doc(("_ts", N(100)), ("unit", S("lb")), ("restSec", N(60)),
                         ("week", O(("1", A([S("r1")])))), ("workouts", A([workout("w1")])))
        let local = doc(("_ts", N(900)), ("unit", S("kg")), ("restSec", N(90)),
                        ("week", O(("2", A([S("rg")])))), ("workouts", A([workout("w9", d: "2026-09-11")])))
        let m = SyncMerge.mergeStates(server, local, prefer: "a")!
        #expect(m["unit"] == S("lb"))
        #expect(numOf(m["restSec"]) == 60)
        #expect(objOf(m["week"])["1"] == A([S("r1")]))
        #expect(ids(m["workouts"]) == ["w1", "w9"])
        let noPrefer = SyncMerge.mergeStates(server, local)!
        #expect(noPrefer["unit"] == S("kg"))
    }

    // MARK: deletions

    @Test func mergeDeletionsLargerAbsWinsAndAddBackWinsTies() {
        let H = 1_800_000_000_000.0
        let a = doc(("routines", O(("R", N(-(H + 2))))), ("workouts", O(("x", N(10)))))
        let b = doc(("routines", O(("R", N(H + 2)))), ("workouts", O(("x", N(20)))))
        let ab = SyncMerge.mergeDeletions(a, b)!, ba = SyncMerge.mergeDeletions(b, a)!
        #expect(objOf(ab["routines"])["R"] == N(-(H + 2)))
        #expect(objOf(ba["routines"])["R"] == N(-(H + 2)))
        #expect(objOf(ab["workouts"])["x"] == N(20))
    }

    @Test func mergeEditsLaterWinsAOnTie() {
        let a = doc(("restSec", N(5)), ("queue", N(9)))
        let b = doc(("restSec", N(9)), ("queue", N(3)))
        let m = SyncMerge.mergeEdits(a, b)!
        #expect(m["restSec"] == N(9))
        #expect(m["queue"] == N(9))
    }

    @Test func stampDeletionsAndApplyDeletionsRemovalWinsAtEqualTime() {
        let W = workout("W", entries: [O(("id", S("bench")), ("sets", A([O(("w", N(100)), ("r", N(5)), ("done", .bool(true)))])))])
        let both = base([("_ts", N(300)), ("workouts", A([W])), ("bodyweight", A([O(("d", S("2026-09-02")), ("w", N(80)), ("t", N(60)))]))])
        var next = both; next["workouts"] = A([]); next["bodyweight"] = A([])
        let stamped = SyncMerge.stampDeletions(both, next, now: 1000)
        #expect(numOf(objOf(objOf(stamped["deleted"])["workouts"])["W"]) == 1000)
        let (out, gone) = SyncMerge.applyDeletions(doc(("workouts", A([W])), ("bodyweight", A([]))), objOf(stamped["deleted"]))
        #expect(arrOf(out["workouts"]).isEmpty) // removal at 1000 >= workoutTime 0
        #expect(gone.count == 1)
    }

    @Test func addBackStampedNegativeWinsOverRemoval() {
        // A favourite starred again after a removal comes back.
        let a = base([("_ts", N(10)), ("favEx", A([S("bench")]))])
        var removed = a; removed["favEx"] = A([])
        removed = SyncMerge.stampDeletions(a, removed, now: 20)
        var again = removed; again["favEx"] = A([S("bench")])
        again = SyncMerge.stampDeletions(removed, again, now: 30)
        #expect(numOf(objOf(objOf(again["deleted"])["favEx"])["bench"]) == -30)
        let merged = SyncMerge.mergeDeletions(objOf(removed["deleted"]), objOf(again["deleted"]))!
        #expect(numOf(objOf(merged["favEx"])["bench"]) == -30)
    }

    // MARK: clock skew / stampChange

    @Test func highestStampReadsEveryKindOfStamp() {
        let s = doc(("_ts", N(1)), ("edited", O(("a", N(5)))), ("deleted", O(("workouts", O(("x", N(-9)))))),
                    ("routines", A([O(("id", S("r")), ("_ts", N(3)), ("_f", O(("name", N(12)))))])),
                    ("plates", O(("kg", O(("_ts", N(7)))))),
                    ("bodyweight", A([O(("d", S("d")), ("t", N(11)))])))
        #expect(SyncMerge.highestStamp(s) == 12)
        #expect(SyncMerge.highestStamp(nil) == 0)
    }

    @Test func stampChangeStampsAfterHighestStampWithSkewedClock() {
        // The copy carries a stamp from a clock that ran ahead; a wall clock far behind must not
        // produce a smaller stamp.
        let prev = doc(("_ts", N(10_000)), ("restSec", N(90)), ("routines", A([routine("r1", name: "Pull")])))
        var next = prev; next["restSec"] = N(95)
        let now = SyncMerge.stampChange(prev, &next, wall: 100)
        #expect(now > 10_000)
        #expect(numOf(objOf(next["edited"])["restSec"]) == now)
        #expect(numOf(next["_ts"]) == 10_000) // stampChange stamps fields, caller sets _ts
    }

    // MARK: reset

    @Test func resetOnlyStampKeepsEntriesMadeAfterItAndKeepsSettings() {
        let R = 5000.0
        let reset = base([("_ts", N(R)), ("resetAt", N(R)), ("restSec", N(90))])
        let W = { (id: String, end: Double, extra: [(String, JSONValue)]) -> JSONValue in
            var rows: [(String, JSONValue)] = [("id", S(id)), ("d", S("2026-09-01")), ("start", N(end - 10)), ("end", N(end)),
                        ("entries", A([O(("id", S("0025")), ("sets", A([O(("w", N(100)), ("r", N(5)), ("done", .bool(true)))])))]))]
            for (k, v) in extra { rows.append((k, v)) }
            return .object(D(uniqueKeysWithValues: rows))
        }
        let stale = base([("_ts", N(6000)), ("restSec", N(45)),
            ("workouts", A([W("old", 1000, []), W("new", 5500, []), W("old-edited", 1000, [("_ts", N(5600))]), W("backfilled", 1000, [("_ts", N(5700))])])),
            ("routines", A([O(("id", S("r-old")), ("name", S("old")), ("ex", A([])), ("_ts", N(100))),
                            O(("id", S("r-new")), ("name", S("new")), ("ex", A([])), ("_ts", N(5800)))])),
            ("bodyweight", A([O(("d", S("2026-08-01")), ("w", N(80)), ("t", N(100))), O(("d", S("2026-09-27")), ("w", N(81)), ("t", N(5900)))])),
            ("customEx", A([O(("id", S("c-old")), ("n", S("old")), ("_ts", N(100))), O(("id", S("c-new")), ("n", S("new")), ("_ts", N(5900)))])),
            ("favEx", A([S("0025")])), ("exNotes", O(("0025", S("seat 4")))),
            ("gymCards", A([O(("id", S("g1")), ("value", S("123")))])),
            ("loadKind", O(("0025", O(("kind", S("single")), ("_ts", N(100)))), ("0100", O(("kind", S("pairs")), ("_ts", N(5900))))))])
        for pair in [(reset, stale), (stale, reset)] {
            let m = SyncMerge.mergeStates(pair.0, pair.1)!
            #expect(Set(ids(m["workouts"])) == Set(["backfilled", "new", "old-edited"]))
            #expect(ids(m["routines"]) == ["r-new"])
            #expect(arrOf(m["bodyweight"]).compactMap { strOf(objOf($0)["d"]) } == ["2026-09-27"])
            #expect(ids(m["customEx"]) == ["c-new"])
            #expect(arrOf(m["favEx"] ?? A([])).isEmpty)
            #expect(objOf(m["exNotes"] ?? O()).isEmpty)
            #expect(arrOf(m["gymCards"] ?? A([])).isEmpty)
            #expect(Set(objOf(m["loadKind"] ?? O()).keys) == Set(["0100"]))
            #expect(numOf(m["restSec"]) == 90)
            #expect(numOf(m["resetAt"]) == R)
            #expect(numOf(m["_ts"]) == 6000)
        }
    }

    @Test func resetIdsDropExactlyWipedEntriesAndKeepUndated() {
        let R = 5000.0
        let set = O(("w", N(100)), ("r", N(5)), ("done", .bool(true)))
        let entry = O(("id", S("0025")), ("sets", A([set])))
        let oldWorkout = O(("id", S("old")), ("d", S("2026-09-01")), ("start", N(R - 5010)), ("end", N(R - 5000)), ("entries", A([entry])))
        let oldRoutine = O(("id", S("r-old")), ("name", S("old")), ("ex", A([])), ("_ts", N(R - 5000)))
        var before = base()
        before["_ts"] = N(R - 1000)
        before["workouts"] = A([oldWorkout])
        before["routines"] = A([oldRoutine])
        var reset = base()
        reset["_ts"] = N(R); reset["resetAt"] = N(R)
        reset["resetIds"] = .object(SyncMerge.resetIdsOf([before]))
        var stale = before
        stale["_ts"] = N(R + 10)
        // An undated workout (no time of its own) must survive a named reset.
        stale["workouts"] = A([oldWorkout, O(("id", S("undated")), ("entries", A([])))])
        let m = SyncMerge.mergeStates(stale, reset)!
        #expect(ids(m["workouts"]) == ["undated"])
    }

    // MARK: stamped maps / units

    @Test func mergeStampedMapNewerEntryWinsSharedKeyAndUnion() {
        let newer = doc(("a", O(("id", S("x")), ("_ts", N(5)))), ("k", O(("id", S("n")), ("_ts", N(2)))))
        let older = doc(("b", O(("id", S("y")), ("_ts", N(3)))), ("k", O(("id", S("o")), ("_ts", N(9)))))
        let m = SyncMerge.mergeStampedMap(newer, older)
        #expect(Set(m.keys) == Set(["a", "b", "k"]))
        #expect(strOf(objOf(m["k"])["id"]) == "o") // older's stamp 9 > newer's 2
        let tied = SyncMerge.mergeStampedMap(doc(("k", O(("id", S("x")), ("_ts", N(5))))),
                                             doc(("k", O(("id", S("y")), ("_ts", N(5))))))
        #expect(strOf(objOf(tied["k"])["id"]) == "x") // newer wins a tie
    }

    private func lifted(_ id: String, w: Double, unit: String, unitSet: JSONValue? = nil, ts: Double) -> D {
        let set = O(("w", N(w)), ("r", N(5)), ("done", .bool(true)))
        let entry = O(("id", S("0025")), ("sets", A([set])))
        let ww = O(("id", S(id)), ("d", S("2026-09-20")), ("start", N(1)), ("end", N(2)), ("entries", A([entry])))
        var d = base()
        d["_ts"] = N(ts); d["unit"] = S(unit)
        d["workouts"] = A([ww])
        // The lb copy (the one whose unit was switched) has no weigh-in of its own: the kg copy's
        // 80 kg is converted into lb before the merge reads it.
        d["bodyweight"] = unit == "kg"
            ? A([O(("d", S("2026-09-27")), ("w", N(80)), ("t", N(ts)))])
            : A([])
        if let unitSet { d["unitSet"] = unitSet }
        return d
    }

    @Test func differentUnitsConvertTheFollowCopyBeforeComparing() {
        let lb = lifted("w1", w: 60, unit: "lb", unitSet: O(("at", N(200)), ("convert", .bool(true))), ts: 200)
        let kg = lifted("w1", w: 60, unit: "kg", ts: 100)
        let m = SyncMerge.mergeStates(kg, lb)!
        #expect(m["unit"] == S("lb")) // the unit chosen last (unitSet.at 200) wins
        #expect(objOf(m["unitSet"]) == ["at": N(200), "convert": .bool(true)])
        // The kg copy is converted into lb before its numbers are read: 80 kg -> 176.4 lb.
        let bw = arrOf(m["bodyweight"]).first { strOf(objOf($0)["d"]) == "2026-09-27" }
        #expect(abs(numOf(objOf(bw)["w"]) - 176.4) < 0.01)
    }

    @Test func labelOnlyUnitSwitchRelabelsRatherThanConverts() {
        let kg = lifted("w1", w: 70, unit: "kg", ts: 100)
        var relabelled = base()
        relabelled["_ts"] = N(200); relabelled["unit"] = S("lb")
        relabelled["unitSet"] = O(("at", N(200)), ("convert", .bool(false)))
        let m = SyncMerge.mergeStates(kg, relabelled)!
        #expect(m["unit"] == S("lb"))
        // convert:false means the kg numbers are only relabelled, not multiplied.
        let w = arrOf(m["workouts"]).first!
        let set = arrOf(objOf(arrOf(objOf(w)["entries"]).first)["sets"]).first!
        #expect(numOf(objOf(set)["w"]) == 70)
        #expect(numOf(objOf(arrOf(m["bodyweight"]).first)["w"]) == 80) // 80 kg, only relabelled
    }

    // MARK: entry field-level merge

    @Test func stampEntryAndMergeEntryKeepBothEdits() {
        let old = doc(("id", S("r1")), ("name", S("Push")), ("ex", A([O(("id", S("bench")), ("sets", N(3)))])))
        var aNew = old; aNew["ex"] = A([O(("id", S("bench")), ("sets", N(5)))])
        var bNew = old; bNew["name"] = S("Push heavy")
        let a = SyncMerge.stampEntry(old, aNew, now: 1000)
        let b = SyncMerge.stampEntry(old, bNew, now: 2000)
        let m = SyncMerge.mergeEntry(a, b)
        #expect(strOf(m["name"]) == "Push heavy")
        #expect(numOf(objOf(arrOf(m["ex"]).first)["sets"]) == 5)
    }

    @Test func stampDeletionsDoesNothingWhenNothingRemoved() {
        let s = base([("_ts", N(10)), ("workouts", A([workout("w1")]))])
        let stamped = SyncMerge.stampDeletions(s, s, now: 1000)
        #expect(stamped["deleted"] == nil)
    }

    @Test func applyDeletionsKeepsEntryEditedAfterRemoval() {
        let w = O(("id", S("W")), ("d", S("2026-09-01")), ("start", N(100)), ("_ts", N(2000)),
                  ("entries", A([])))
        let del = doc(("workouts", O(("W", N(1000)))))
        let (out, gone) = SyncMerge.applyDeletions(doc(("workouts", A([w]))), del)
        #expect(arrOf(out["workouts"]).count == 1) // edit at 2000 > removal 1000
        #expect(gone.isEmpty)
    }

    // MARK: stamping writers

    @Test func stampEditsStampsEachSettingAndPlanDay() {
        var prev = base()
        prev["week"] = O(("1", A([S("r1")])))
        prev["restSec"] = N(90); prev["sound"] = .bool(true)
        var next = prev
        var wk = objOf(prev["week"]); wk["3"] = A([S("upperB")]); next["week"] = .object(wk)
        next["restSec"] = N(120); next["sound"] = .bool(false)
        let stamped = SyncMerge.stampEdits(prev, next, now: 500)
        let ed = objOf(stamped["edited"])
        #expect(numOf(ed["week.3"]) == 500)
        #expect(numOf(ed["restSec"]) == 500)
        #expect(numOf(ed["sound"]) == 500)
    }

    @Test func stampRestoreMarksAddBackAndStampsSettings() {
        var withFav = base(); withFav["favEx"] = A([S("bench")])
        var removed = base(); removed["favEx"] = A([])
        removed = SyncMerge.stampDeletions(withFav, removed, now: 20)
        var restore = base(); restore["favEx"] = A([S("bench")])
        let stamped = SyncMerge.stampRestore(restore, others: [removed], now: 100)
        #expect(numOf(objOf(objOf(stamped["deleted"])["favEx"])["bench"]) == -100)
        #expect(numOf(objOf(stamped["edited"])["restSec"]) == 100)
        #expect(numOf(objOf(stamped["edited"])["routineOrder"]) == 100)
    }

    @Test func stampRoutinesStampsEditedAndNewOnly() {
        let prev: [JSONValue] = [O(("id", S("push")), ("name", S("push")), ("ex", A([])), ("_ts", N(5))),
                                 O(("id", S("pull")), ("name", S("pull")), ("ex", A([])), ("_ts", N(6)))]
        var next = prev
        next[0] = O(("id", S("push")), ("name", S("push2")), ("ex", A([])), ("_ts", N(5)))
        next.append(O(("id", S("core")), ("name", S("core")), ("ex", A([]))))
        let out = SyncMerge.stampRoutines(prev, next, now: 1000)
        #expect(numOf(objOf(out[0])["_ts"]) == 1000)
        #expect(numOf(objOf(out[1])["_ts"]) == 6)
        #expect(numOf(objOf(out[2])["_ts"]) == 1000)
    }

    @Test func stampReplaceRecordsRemovalsFromOtherCopies() {
        var other = base(); other["workouts"] = A([workout("gone")])
        var replacing = base(); replacing["workouts"] = A([])
        let out = SyncMerge.stampReplace(replacing, others: [other], now: 500)
        #expect(numOf(objOf(objOf(out["deleted"])["workouts"])["gone"]) == 500)
    }

    @Test func applyEditsKeepsChangesFromBothCopies() {
        var s0 = base(); s0["_ts"] = N(100); s0["week"] = O(("1", A([S("r1")])))
        s0["restSec"] = N(90); s0["sound"] = .bool(true)
        var phone = s0; var pw = objOf(phone["week"]); pw["3"] = A([S("upperB")]); phone["week"] = .object(pw)
        phone["restSec"] = N(120)
        var phoneS = SyncMerge.stampEdits(s0, phone, now: 500); phoneS["_ts"] = N(500)
        var desk = s0; desk["sound"] = .bool(false)
        var deskS = SyncMerge.stampEdits(s0, desk, now: 900); deskS["_ts"] = N(900)
        let m = SyncMerge.mergeStates(deskS, phoneS)!
        #expect(objOf(m["week"])["3"] == A([S("upperB")]))
        #expect(numOf(m["restSec"]) == 120)
        #expect(m["sound"] == .bool(false))
    }

    @Test func mergeCoachJoinsChatAndRespectsCaps() {
        var chatA: [JSONValue] = [], chatB: [JSONValue] = []
        for i in 0..<45 { chatA.append(O(("id", S("a\(i)")), ("at", N(Double(i + 1))))) }
        for i in 0..<10 { chatB.append(O(("id", S("b\(i)")), ("at", N(Double(100 + i))))) }
        let coach = SyncMerge.mergeCoach(O(("chat", A(chatA))), O(("chat", A(chatB))))!
        #expect(arrOf(objOf(coach)["chat"]).count == 40)
    }

    @Test func mergeResetIdsJoinsAndCaps() {
        let a = doc(("workouts", A([S("a"), S("b")])))
        let b = doc(("workouts", A([S("b"), S("c")])), ("routines", A([S("r")])))
        let m = SyncMerge.mergeResetIds(a, b)
        #expect(arrOf(m["workouts"]) == [S("a"), S("b"), S("c")])
        #expect(arrOf(m["routines"]) == [S("r")])
        var many: [JSONValue] = []
        for i in 0..<(SyncMerge.resetIdMax + 5) { many.append(S("w\(i)")) }
        let capped = SyncMerge.mergeResetIds(doc(("workouts", A(many))), nil)
        #expect(arrOf(capped["workouts"]).count == SyncMerge.resetIdMax)
        #expect(arrOf(capped["workouts"]).last == S("w\(SyncMerge.resetIdMax + 4)"))
    }
}
