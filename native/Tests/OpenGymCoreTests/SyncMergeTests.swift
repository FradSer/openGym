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
private func bw(_ d: String, _ w: Double, _ t: Double) -> JSONValue { O(("d", S(d)), ("w", N(w)), ("t", N(t))) }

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

    @Test func mergeBodyweightOneEntryPerDayLaterEditAndTypedInWin() {
        let a: [JSONValue] = [bw("2026-09-02", 80, 5)]
        let b: [JSONValue] = [bw("2026-09-01", 81, 1), bw("2026-09-02", 79, 9)]
        let out = SyncMerge.mergeBodyweight(a, b)
        #expect(out.compactMap { strOf(objOf($0)["d"]) } == ["2026-09-01", "2026-09-02"])
        #expect(numOf(objOf(out[1])["w"]) == 79)
        // A typed-in weigh-in beats a health-hub reading regardless of time.
        let hub: [JSONValue] = [O(("d", S("2026-09-01")), ("w", N(99)), ("t", N(999)), ("src", S("health")))]
        let typed: [JSONValue] = [bw("2026-09-01", 80, 1)]
        #expect(numOf(objOf(SyncMerge.mergeBodyweight(hub, typed)[0])["w"]) == 80)
    }

    // MARK: mergeStates of two full copies (mirrors several upstream mergeStates scenarios)

    private func A1() -> D {
        var d = base()
        d["_ts"] = N(200); d["restSec"] = N(120)
        d["week"] = O(("1", A([S("rA")])))
        d["workouts"] = A([workout("w1"), workout("wA", d: "2026-09-03")])
        d["routines"] = A([routine("shared", name: "from A"), routine("onlyA")])
        d["bodyweight"] = A([bw("2026-09-01", 80, 10)])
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
        d["bodyweight"] = A([bw("2026-09-01", 79, 20), bw("2026-08-30", 82, 1)])
        d["customEx"] = A([O(("id", S("cB")), ("name", S("B ex")))])
        d["favEx"] = A([S("y"), S("z")])
        d["exWeights"] = O(("sq", O(("w", N(110)))), ("dl", O(("w", N(140)))))
        d["exNotes"] = O(("dl", S("B note")))
        d["barWeights"] = O(("dl", N(15)))
        d["gymCards"] = A([O(("id", S("g2")), ("value", S("2")))])
        d["_rev"] = N(8)
        return d
    }

    @Test func twoFullCopiesMergeWithoutLossAndTheNewestDecides() {
        let a = A1(), b = B1()
        let m = SyncMerge.mergeStates(a, b)!
        // No entity of either side disappears; ids stay unique.
        #expect(Set(ids(m["workouts"])) == Set(["w1", "wA", "wB"]) && ids(m["workouts"]).count == 3)
        #expect(Set(ids(m["routines"])) == Set(["onlyA", "onlyB", "shared"]))
        #expect(Set(ids(m["customEx"])) == Set(["cA", "cB"]))
        #expect(Set(ids(m["gymCards"])) == Set(["g1", "g2"]))
        #expect(arrOf(m["bodyweight"]).compactMap { strOf(objOf($0)["d"]) } == ["2026-08-30", "2026-09-01"])
        #expect(arrOf(m["favEx"]) == [S("x"), S("y"), S("z")])
        // The newer copy decides settings, the plan week and a shared id; the other way round too.
        #expect(numOf(m["restSec"]) == 120)
        #expect(objOf(m["week"])["1"] == A([S("rA")]))
        let shared = arrOf(m["routines"]).first { strOf(objOf($0)["id"]) == "shared" }
        #expect(strOf(objOf(shared)["name"]) == "from A")
        var older = A1(); older["_ts"] = N(50)
        let m2 = SyncMerge.mergeStates(B1(), older)!
        #expect(numOf(m2["restSec"]) == 60)
        let shared2 = arrOf(m2["routines"]).first { strOf(objOf($0)["id"]) == "shared" }
        #expect(strOf(objOf(shared2)["name"]) == "from B")
        // Bodyweight keeps the later-edited entry of a day, exWeights the larger weight, notes union.
        let day = arrOf(m["bodyweight"]).first { strOf(objOf($0)["d"]) == "2026-09-01" }
        #expect(numOf(objOf(day)["w"]) == 79)
        let ew = objOf(m["exWeights"])
        #expect([numOf(objOf(ew["sq"])["w"]), numOf(objOf(ew["bp"])["w"]), numOf(objOf(ew["dl"])["w"])] == [110, 60, 140])
        #expect(objOf(m["exNotes"]) == ["sq": S("A note"), "dl": S("B note")])
        #expect(objOf(m["barWeights"]) == ["sq": N(20), "dl": N(15)])
        // Workouts are sorted by day, _ts is the later one, _rev is dropped.
        #expect(arrOf(m["workouts"]).compactMap { strOf(objOf($0)["d"]) } == ["2026-09-01", "2026-09-02", "2026-09-03"])
        #expect(numOf(m["_ts"]) == 200)
        #expect(m["_rev"] == nil)
        // The inputs are never touched, not even by mutating the merged document.
        var mutable = m
        mutable["workouts"] = A([])
        #expect(a == A1() && b == B1())
    }

    @Test func mergingIsCommutativeAssociativeAndIdempotentOnUnionFields() {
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

    @Test func missingSidesNullListsBookkeepingAndUnknownTopLevelKeys() {
        // A missing side returns the other unchanged; null lists are tolerated.
        #expect(SyncMerge.mergeStates(A1(), nil) == A1())
        #expect(SyncMerge.mergeStates(nil, B1()) == B1())
        let sparse = doc(("_ts", N(5)), ("workouts", .null), ("routines", .null))
        let m = SyncMerge.mergeStates(sparse, doc(("_ts", N(1)), ("workouts", A([workout("w")]))))!
        #expect(ids(m["workouts"]) == ["w"])
        #expect(arrOf(m["bodyweight"]).isEmpty)
        // Server bookkeeping never rides along; the active session does; unknown fields from the
        // newer copy do.
        let book = base([("_ts", N(2)), ("_rev", N(9)), ("_wid", S("w")), ("_wids", A([S("x")])),
                         ("_unstamped", O()), ("_prior", O()), ("active", O(("id", S("live")))),
                         ("futureSetting", S("kept")), ("mystery", O(("x", N(1))))])
        let m2 = SyncMerge.mergeStates(book, base([("_ts", N(1))]))!
        for k in ["_rev", "_wid", "_wids", "_unstamped", "_prior"] { #expect(m2[k] == nil) }
        #expect(m2["active"]?.object != nil)
        #expect(m2["futureSetting"] == S("kept"))
        #expect(m2["mystery"] == O(("x", N(1))))
    }

    @Test func workoutWithoutIdKeptOnceByDayAndStart() {
        let legacy = O(("d", S("2026-09-01")), ("start", N(5)), ("entries", A([])))
        let m = SyncMerge.mergeStates(
            doc(("_ts", N(2)), ("workouts", A([legacy]))),
            doc(("_ts", N(1)), ("workouts", A([legacy, O(("d", S("2026-09-01")), ("start", N(6)), ("entries", A([])))]))))!
        #expect(arrOf(m["workouts"]).count == 2)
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
        let a = doc(("routines", O(("R", N(-2)))), ("workouts", O(("x", N(10)))))
        let b = doc(("routines", O(("R", N(2)))), ("workouts", O(("x", N(20)))))
        let ab = SyncMerge.mergeDeletions(a, b)!, ba = SyncMerge.mergeDeletions(b, a)!
        #expect(objOf(ab["routines"])["R"] == N(-2))
        #expect(objOf(ba["routines"])["R"] == N(-2))
        #expect(objOf(ab["workouts"])["x"] == N(20))
    }

    @Test func mergeEditsLaterWinsAOnTie() {
        let a = doc(("restSec", N(5)), ("queue", N(9)))
        let b = doc(("restSec", N(9)), ("queue", N(3)))
        let m = SyncMerge.mergeEdits(a, b)!
        #expect(m["restSec"] == N(9))
        #expect(m["queue"] == N(9))
    }

    @Test func applyDeletionsRemovesOrKeepsByEditTime() {
        let w = O(("id", S("W")), ("_ts", N(1000)), ("entries", A([])))
        let (out, gone) = SyncMerge.applyDeletions(doc(("workouts", A([w]))), doc(("workouts", O(("W", N(1000))))))
        #expect(arrOf(out["workouts"]).isEmpty && gone.count == 1)  // a removal at the edit time wins
        let edited = O(("id", S("W")), ("d", S("2026-09-01")), ("start", N(100)), ("_ts", N(2000)), ("entries", A([])))
        let (kept, gone2) = SyncMerge.applyDeletions(doc(("workouts", A([edited]))), doc(("workouts", O(("W", N(1000))))))
        #expect(arrOf(kept["workouts"]).count == 1 && gone2.isEmpty)  // an edit after the removal stays
    }

    // MARK: reset

    @Test func resetOnlyStampKeepsEntriesMadeAfterItAndKeepsSettings() {
        let R = 5000.0
        let reset = base([("_ts", N(R)), ("resetAt", N(R)), ("restSec", N(90))])
        func W(_ id: String, _ end: Double, _ ts: Double? = nil) -> JSONValue {
            var w = doc(("id", S(id)), ("d", S("2026-09-01")), ("start", N(end - 10)), ("end", N(end)),
                        ("entries", A([O(("id", S("0025")), ("sets", A([O(("w", N(100)), ("r", N(5)), ("done", .bool(true)))])))])))
            if let ts { w["_ts"] = N(ts) }
            return .object(w)
        }
        let stale = base([("_ts", N(6000)), ("restSec", N(45)),
            ("workouts", A([W("old", 1000), W("new", 5500), W("old-edited", 1000, 5600), W("backfilled", 1000, 5700)])),
            ("routines", A([O(("id", S("r-old")), ("name", S("old")), ("ex", A([])), ("_ts", N(100))),
                            O(("id", S("r-new")), ("name", S("new")), ("ex", A([])), ("_ts", N(5800)))])),
            ("bodyweight", A([bw("2026-08-01", 80, 100), bw("2026-09-27", 81, 5900)])),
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
            #expect(arrOf(m["favEx"]).isEmpty)
            #expect(objOf(m["exNotes"]).isEmpty)
            #expect(arrOf(m["gymCards"]).isEmpty)
            #expect(Set(objOf(m["loadKind"]).keys) == Set(["0100"]))
            #expect(numOf(m["restSec"]) == 90); #expect(numOf(m["resetAt"]) == R); #expect(numOf(m["_ts"]) == 6000)
        }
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
        d["bodyweight"] = unit == "kg" ? A([bw("2026-09-27", 80, ts)]) : A([])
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
        let bwDay = arrOf(m["bodyweight"]).first { strOf(objOf($0)["d"]) == "2026-09-27" }
        #expect(abs(numOf(objOf(bwDay)["w"]) - 176.4) < 0.01)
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

    @Test func mergeEntryKeepsBothEdits() {
        let a = doc(("id", S("r1")), ("name", S("Push")), ("_ts", N(1000)), ("_f", O(("ex", N(1000)))),
                    ("ex", A([O(("id", S("bench")), ("sets", N(5)))])))
        let b = doc(("id", S("r1")), ("name", S("Push heavy")), ("_ts", N(2000)), ("_f", O(("name", N(2000)))),
                    ("ex", A([O(("id", S("bench")), ("sets", N(3)))])))
        let m = SyncMerge.mergeEntry(a, b)
        #expect(strOf(m["name"]) == "Push heavy")
        #expect(numOf(objOf(arrOf(m["ex"]).first)["sets"]) == 5)
    }

    @Test func mergeStatesKeepsStampedEditsFromBothCopies() {
        let s0 = base([("_ts", N(100)), ("sound", .bool(true))])
        var phone = s0
        phone["week"] = O(("3", A([S("upperB")])))
        phone["restSec"] = N(120); phone["_ts"] = N(500); phone["edited"] = O(("week.3", N(500)), ("restSec", N(500)))
        var desk = s0; desk["sound"] = .bool(false); desk["_ts"] = N(900); desk["edited"] = O(("sound", N(900)))
        let m = SyncMerge.mergeStates(desk, phone)!
        #expect(objOf(m["week"])["3"] == A([S("upperB")]))
        #expect(numOf(m["restSec"]) == 120)
        #expect(m["sound"] == .bool(false))
    }

    @Test func mergeCoachJoinsChatAndRespectsCaps() {
        var chatA: [JSONValue] = [], chatB: [JSONValue] = []
        for i in 0..<41 { chatA.append(O(("id", S("a\(i)")), ("at", N(Double(i + 1))))) }
        chatB.append(O(("id", S("b0")), ("at", N(100))))
        let coach = SyncMerge.mergeCoach(O(("chat", A(chatA))), O(("chat", A(chatB))))!
        #expect(arrOf(objOf(coach)["chat"]).count == 40)
    }

    @Test func mergeResetIdsJoinsAndCaps() {
        let a = doc(("workouts", A([S("a"), S("b")])))
        let b = doc(("workouts", A([S("b"), S("c")])), ("routines", A([S("r")])))
        let m = SyncMerge.mergeResetIds(a, b)
        #expect(arrOf(m["workouts"]) == [S("a"), S("b"), S("c")])
        #expect(arrOf(m["routines"]) == [S("r")])
        let many = (0..<(SyncMerge.resetIdMax + 5)).map { S("w\($0)") }
        let capped = SyncMerge.mergeResetIds(doc(("workouts", A(many))), nil)
        #expect(arrOf(capped["workouts"]).count == SyncMerge.resetIdMax)
        #expect(arrOf(capped["workouts"]).last == S("w\(SyncMerge.resetIdMax + 4)"))
    }
}
