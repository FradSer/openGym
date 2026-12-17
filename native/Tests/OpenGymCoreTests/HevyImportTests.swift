// SPDX-License-Identifier: AGPL-3.0-or-later
import Testing
@testable import OpenGymCore

// Fixtures mirror frontend/src/lib/import-hevy.test.js and import-hevy.hostile.test.js.
// Every assertion describes an observed value of the pure conversion.

@Suite("Hevy semantic import")
struct HevyImportTests {
    private func o(_ pairs: [String: JSONValue]) -> JSONValue { .object(pairs) }
    private func a(_ xs: [JSONValue]) -> JSONValue { .array(xs) }
    private func s(_ x: String) -> JSONValue { .string(x) }
    private func n(_ x: Double) -> JSONValue { .number(x) }
    private let N = JSONValue.null

    private func set(_ type: String, _ w: JSONValue = .null, _ r: JSONValue = .null,
                     dist: JSONValue = .null, secs: JSONValue = .null, rpe: JSONValue = .null, rir: JSONValue = .null) -> JSONValue {
        o(["type": s(type), "weight_kg": w, "reps": r, "distance_meters": dist, "duration_seconds": secs, "rpe": rpe, "rir": rir])
    }
    private func ex(_ tid: String, _ sets: [JSONValue], title: String? = nil, superset: JSONValue = .null) -> JSONValue {
        var e: [String: JSONValue] = ["exercise_template_id": s(tid), "sets": a(sets), "superset_id": superset]
        if let title { e["title"] = s(title) }
        return o(e)
    }

    private var templates: [JSONValue] {
        [
            o(["id": s("3303376C"), "title": s("Elliptical Trainer"), "type": s("distance_duration"), "primary_muscle_group": s("cardio")]),
            o(["id": s("4E5257DE"), "title": s("Lat Pulldown - Close Grip (Cable)"), "type": s("weight_reps"), "primary_muscle_group": s("lats")]),
            o(["id": s("DEADBEEF"), "title": s("My Invented Landmine Twist"), "type": s("weight_reps"), "primary_muscle_group": s("abdominals")]),
        ]
    }

    private var workout: JSONValue {
        o([
            "id": s("w1"), "title": s("Oberkörper 2"),
            "start_time": s("2026-08-25T10:10:24+00:00"), "end_time": s("2026-08-25T11:10:08+00:00"),
            "exercises": a([
                ex("3303376C", [set("normal", dist: n(480), secs: n(180))], title: "Crosstrainer"),
                ex("4E5257DE", [set("warmup", n(25), n(15)), set("normal", n(52), n(15), rpe: n(8)), set("normal", n(52), n(10))],
                   title: "Latzug - Enger Griff (Kabel)"),
                ex("DEADBEEF", [set("normal", n(20), n(12))], title: "Meine Eigenkreation"),
            ]),
        ])
    }

    private func env(_ ws: [JSONValue], _ ts: [JSONValue]? = nil, routines: [JSONValue] = [], body: [JSONValue] = []) throws -> HevyImport.Envelope {
        try HevyImport.envelope(templates: ts ?? templates, workouts: ws, routines: routines, bodyMeasurements: body)
    }
    private func sets(_ workout: JSONValue, entry: Int = 0) -> [[String: JSONValue]] {
        (workout.object?["entries"]?.array?[entry].object?["sets"]?.array ?? []).compactMap { $0.object }
    }
    private func entries(_ workout: JSONValue) -> [[String: JSONValue]] {
        (workout.object?["entries"]?.array ?? []).compactMap { $0.object }
    }
    private func hostile(_ extra: [String: JSONValue]) -> JSONValue {
        var base: [String: JSONValue] = [
            "id": s("w1"), "title": s("Push"), "start_time": s("2024-03-07T12:00:00Z"), "end_time": s("2024-03-07T13:00:00Z"),
            "exercises": a([ex("4E5257DE", [set("normal", n(50), n(5))], title: "Latzug")]),
        ]
        for (k, v) in extra { base[k] = v }
        return o(base)
    }

    @Test func importIdMatchesUpstreamCyrb53() {
        #expect(HevyImport.importId("A", "hello") == "A19jqrdkps12")
        #expect(HevyImport.importId("A", "Hevy|DEADBEEF") == "A59ogi04vfw")
        #expect(HevyImport.importId("A", "Hevy|3303376C") == "A2a0nnek6v6d")
        #expect(HevyImport.importId("A", "") == "Awvjl67o803")
    }

    @Test func bodyPartNeverLeaksPrototypeNames() {
        #expect(HevyImport.bodyPart("__proto__") == "upper legs")
        #expect(HevyImport.bodyPart("constructor") == "upper legs")
        #expect(HevyImport.bodyPart("abdominals") == "waist")
        #expect(HevyImport.bodyPart("cardio") == "cardio")
    }

    @Test func localWhenReadsISOTimestampsAndRejectsNonTimes() {
        #expect(HevyImport.localWhen("2026-08-25T10:10:24Z")?.day == "2026-08-25")
        #expect(HevyImport.localWhen("2026-08-25T10:10:24Z")?.ms == 36_624_000)
        #expect(HevyImport.localWhen(nil) == nil)
        #expect(HevyImport.localWhen("garbage") == nil)
        #expect(HevyImport.localWhen("2026-09-06T23:30:00")?.day == "2026-09-06")
    }

    @Test func mapsByTemplateIdAndCreatesOneDeterministicCustom() throws {
        let r = HevyImport.convert(try env([workout]))
        #expect(r.workouts.count == 1)
        let w = r.workouts[0]
        #expect(w.object?["d"]?.string == "2026-08-25")
        #expect(w.object?["name"]?.string == "Oberkörper 2")
        let byID: [String: [String: JSONValue]] = Dictionary(uniqueKeysWithValues: entries(w).map { ($0["id"]!.string!, $0) })
        // "Crosstrainer" is localized; only 3303376C could resolve to 2141.
        let elliptical = byID["2141"]?["sets"]?.array?.first?.object
        #expect(elliptical?["min"]?.number == 3)
        #expect(elliptical?["speed"]?.number == 9.6)
        let pd = (byID["6392"]?["sets"]?.array ?? []).compactMap { $0.object }
        #expect(pd[0]["w"]?.number == 25 && pd[0]["r"]?.number == 15 && pd[0]["phase"]?.string == "warmup")
        #expect(pd[1]["w"]?.number == 52 && pd[1]["r"]?.number == 15 && pd[1]["rpe"]?.number == 8)
        #expect(byID["6392"]?["topW"]?.number == 52)
        #expect(r.counts.warmups == 1 && r.counts.rpeSets == 1)
        // 52x15 + 52x10 + 20x12 = 1540; warm-up excluded.
        #expect(w.object?["vol"]?.number == 1540)
        let custom = entries(w).first { ($0["id"]?.string ?? "").hasPrefix("im") }
        let cid = custom?["id"]?.string ?? ""
        #expect(cid == HevyImport.importId("im", "Hevy|DEADBEEF"))
        let def = r.customExercises.compactMap { $0.object }.first { $0["id"]?.string == cid }
        #expect(def?["n"]?.string == "my invented landmine twist")
        #expect(def?["bp"]?.string == "waist") // abdominals
        #expect(r.unmatchedNames.contains("My Invented Landmine Twist"))
        #expect(r.counts.matched == 2 && r.counts.created == 1)
        #expect(r.fileUnit == "kg")
    }

    @Test func weightsKeepTheHundredthAndConvertIntoLb() throws {
        let w = o(["id": s("w1"), "title": s("Push"), "start_time": s("2026-08-25T10:00:00Z"), "end_time": s("2026-08-25T11:00:00Z"),
                   "exercises": a([ex("4E5257DE", [set("normal", n(20.41), n(5))])])])
        let kg = HevyImport.convert(try env([w]), options: .init(unit: .kg))
        let lb = HevyImport.convert(try env([w]), options: .init(unit: .lb))
        #expect(sets(kg.workouts[0])[0]["w"]?.number == 20.41)
        #expect(sets(lb.workouts[0])[0]["w"]?.number == 45) // 20.41 kg is 45 lb
        #expect(lb.converted == true && kg.converted == false)
    }

    @Test func twoSessionsOnOneLocalDayStayApart() throws {
        let am = o(["id": s("a"), "title": s("AM"), "start_time": s("2026-08-25T10:00:00Z"), "end_time": s("2026-08-25T11:00:00Z"),
                    "exercises": a([ex("3303376C", [set("normal", dist: n(480), secs: n(180))])])])
        let pm = o(["id": s("b"), "title": s("PM"), "start_time": s("2026-08-25T18:00:00Z"), "end_time": s("2026-08-25T19:00:00Z"),
                    "exercises": a([ex("4E5257DE", [set("normal", n(50), n(10))])])])
        let r = HevyImport.convert(try env([am, pm]))
        #expect(r.workouts.count == 2)
        #expect(r.workouts.map { $0.object?["name"]?.string ?? "" } == ["AM", "PM"])
        #expect(r.workouts[0].object?["id"]?.string != r.workouts[1].object?["id"]?.string)
    }

    @Test func sessionEndingPastMidnightKeepsItsLength() throws {
        let late = o(["id": s("w1"), "start_time": s("2026-09-06T23:30:00Z"), "end_time": s("2026-09-07T00:20:00Z"),
                      "exercises": a([ex("4E5257DE", [set("normal", n(50), n(5))])])])
        let w = HevyImport.convert(try env([late])).workouts[0]
        #expect(w.object?["d"]?.string == "2026-09-06")
        #expect((w.object?["end"]?.number ?? 0) - (w.object?["start"]?.number ?? 0) == 50 * 60_000)
    }

    @Test func previewCountsAnExerciseInBothPartsOnce() throws {
        let exercises: [JSONValue] = [
            ex("4E5257DE", [set("normal", n(50), n(10))], title: "Lat Pulldown - Close Grip (Cable)"),
            ex("my-own-template", [set("normal", n(2), n(15))], title: "Lying Neck Rotation"),
        ]
        let w = o(["id": s("w1"), "title": s("Neck"), "start_time": s("2026-01-12T10:00:00Z"), "end_time": s("2026-01-12T11:00:00Z"), "exercises": a(exercises)])
        let e = try env([w], routines: [o(["id": s("r1"), "title": s("Neck"), "exercises": a(exercises)])])
        let p = HevyImport.preview(e)
        #expect(p.matched == 1 && p.created == 1)
        #expect(p.templateCount == 3 && p.workoutItems == 1 && p.routineItems == 1)
        #expect(p.from == "2026-01-12" && p.to == "2026-01-12")
        #expect(HevyImport.preview(e, options: .init(workouts: false)).matched == 1)
        let none = HevyImport.preview(e, options: .init(workouts: false, routines: false))
        #expect(none.matched == 0 && none.created == 0)
    }

    @Test func routineConfigsKeepSupersetAdjacencyAndDropSingletons() throws {
        let routine: JSONValue = o([
            "id": s("r1"), "title": s("Oberkörper 2"),
            "exercises": a([
                ex("3303376C", [set("normal", dist: n(480), secs: n(180))], title: "Crosstrainer"),
                ex("4E5257DE", [set("warmup", n(25), n(15)), set("normal", n(52), n(15)), set("normal", n(52), n(12)), set("normal", n(52), n(12))],
                   title: "Latzug", superset: n(1)),
                ex("914F3A96", [set("normal", n(20), n(12)), set("normal", n(20), n(12))], title: "Row partner", superset: n(1)),
                ex("DEADBEEF", [set("normal", n(2), n(5))], superset: s("ghost")),
            ]),
        ])
        let r = HevyImport.convert(try env([], routines: [routine]))
        #expect(r.routines.count == 1)
        let cfg = r.routines[0].object!
        #expect(cfg["name"]?.string == "Oberkörper 2")
        let cfgs = (cfg["ex"]?.array ?? []).compactMap { $0.object }
        #expect(cfgs.count == 4)
        #expect(cfgs[0]["id"]?.string == "2141" && cfgs[0]["min"]?.number == 3)
        #expect(cfgs[1]["id"]?.string == "6392" && cfgs[1]["sets"]?.number == 3 && cfgs[1]["reps"]?.number == 15)
        #expect(cfgs[1]["weight"]?.number == 52 && cfgs[1]["warmupSets"]?.number == 1)
        #expect(cfgs[2]["id"]?.string == "0327")
        #expect(cfgs[1]["sg"]?.string != nil && cfgs[1]["sg"]?.string == cfgs[2]["sg"]?.string)
        #expect(cfgs[0]["sg"] == nil) // its superset_id was null
        #expect(cfgs[3]["sg"] == nil) // its partner never arrived
    }

    @Test func bodyweightSkipsUndatedOrNonPositiveWeightsAndKeepsTheHundredth() throws {
        let body: [JSONValue] = [
            o(["date": s("2026-08-23"), "weight_kg": n(83.25), "created_at": s("2026-08-23T18:22:48.070Z")]),
            o(["date": n(12345), "weight_kg": n(80)]),
            o(["date": s("garbage"), "weight_kg": n(80)]),
            o(["date": s("2024-03-08"), "weight_kg": n(-1)]),
            o(["date": s("2024-03-11T09:00:00Z"), "weight_kg": s("80.5"), "created_at": s("garbage")]),
            o(["date": s("2024-03-07"), "weight_kg": n(80)]), o(["date": s("2024-03-07"), "weight_kg": n(81)]),
        ]
        let bw = HevyImport.convert(try env([], body: body)).bodyweight
        #expect(bw.count == 3)   // 2024-03-07, 2024-03-11 and 2026-08-23; the rest are skipped
        let target = bw.compactMap { $0.object }.first { $0["d"]?.string == "2024-03-11" }
        #expect(target?["w"]?.number == 80.5)
        #expect(target?["t"]?.number.map { $0.isFinite } == true)   // invalid created_at -> finite fallback
        #expect(bw.first?.object?["w"]?.number == 81)               // two readings on 2024-03-07, the last wins
        #expect(bw.last?.object?["w"]?.number == 83.25)
        let lb = HevyImport.convert(try env([], body: body), options: .init(unit: .lb)).bodyweight
        #expect(lb.last?.object?["w"]?.number == 183.53)
    }

    @Test func nonTextWorkoutTitleNeverReachesStoredName() throws {
        for title: JSONValue in [o([:]), a([s("a"), o(["b": n(1)])]), n(12345), .bool(true), N] {
            let r = HevyImport.convert(try env([hostile(["title": title])]))
            #expect(r.workouts.count == 1)
            #expect(r.workouts[0].object?["name"]?.string != nil)
        }
    }

    @Test func wrongTypedListsAndEmptySetsImportNothing() throws {
        #expect(HevyImport.convert(try env([hostile(["exercises": s("abc")])])).workouts.isEmpty)
        let strSets = a([o(["exercise_template_id": s("4E5257DE"), "sets": s("abc")])])
        #expect(HevyImport.convert(try env([hostile(["exercises": strSets])])).workouts.isEmpty)
        let noMeasure = a([ex("4E5257DE", [set("normal")])])
        let r = HevyImport.convert(try env([hostile(["exercises": noMeasure])]))
        #expect(r.workouts.isEmpty)
        #expect(r.customExercises.isEmpty && r.counts.created == 0) // resolve ran, but nothing landed
    }

    @Test func numbersThatAreNotNumbersAreHandled() throws {
        let numeric = a([ex("4E5257DE", [set("normal", s("52.5"), s("5"))])])
        let first = sets(HevyImport.convert(try env([hostile(["exercises": numeric])])).workouts[0])[0]
        #expect(first["w"]?.number == 52.5 && first["r"]?.number == 5)
        let badRpe = a([ex("4E5257DE", [set("normal", n(50), n(5), rpe: s("abc"))])])
        #expect(HevyImport.convert(try env([hostile(["exercises": badRpe])])).counts.rpeSets == 0)
        let capRpe = a([ex("4E5257DE", [set("normal", n(50), n(5), rpe: n(1e9))])])
        let capped = sets(HevyImport.convert(try env([hostile(["exercises": capRpe])])).workouts[0])[0]
        #expect(capped["rpe"]?.number == 10)
        // A non-finite distance would otherwise divide into NaN speed.
        let timed = a([ex("4E5257DE", [set("normal", dist: s("abc"), secs: n(600))])])
        let cardio = sets(HevyImport.convert(try env([hostile(["exercises": timed])])).workouts[0])[0]
        #expect(cardio["min"]?.number == 10 && cardio["speed"]?.number == 0)
    }

    @Test func badStartSkipsSessionAndBadEndFallsBackToStart() throws {
        for start: JSONValue in [s("garbage"), o([:]), a([]), N, n(0), .bool(false), s("")] {
            let r = HevyImport.convert(try env([hostile(["start_time": start])]))
            #expect(r.workouts.isEmpty && r.counts.skipped == 1) // null must not file under 1970
        }
        for end: JSONValue in [s("garbage"), N, o([:])] {
            let w = HevyImport.convert(try env([hostile(["end_time": end])])).workouts[0]
            #expect(w.object?["end"]?.number == w.object?["start"]?.number)
        }
    }

    @Test func prototypeMuscleGroupStillGetsARealBodyPart() throws {
        let tpl = [o(["id": s("ZZZ1"), "title": s("Zorb"), "primary_muscle_group": s("__proto__")])]
        let w = hostile(["exercises": a([ex("ZZZ1", [set("normal", n(50), n(5))])])])
        let r = HevyImport.convert(try env([w], tpl))
        #expect(r.customExercises.count == 1)
        #expect(r.customExercises[0].object?["bp"]?.string == "upper legs")
    }

    @Test func priorCustomKeepsOneIdInsteadOfInventingAnother() throws {
        let w = hostile(["exercises": a([ex("DEADBEEF", [set("normal", n(20), n(12))])])])
        let existing = o(["id": s("cu1"), "n": s("my invented landmine twist"), "bp": s("waist")])
        let r = HevyImport.convert(try env([w]), options: .init(customExercises: [existing]))
        #expect(entries(r.workouts[0])[0]["id"]?.string == "cu1")
        #expect(r.customExercises.isEmpty)
    }

    @Test func dropSetsRirAndFailureAreMapped() throws {
        let rows: [JSONValue] = [set("normal", n(60), n(8), rir: n(2)), set("dropset", n(40), n(6)), set("failure", n(50), n(5))]
        let w = hostile(["exercises": a([ex("4E5257DE", rows, superset: n(7))])])
        let r = HevyImport.convert(try env([w]))
        let e = entries(r.workouts[0])[0]
        let ss = (e["sets"]?.array ?? []).compactMap { $0.object }
        #expect(ss.count == 2) // the drop rides on the previous row, not a new set
        #expect(ss[0]["type"]?.string == "dropset" && ss[0]["drops"]?.array?.count == 1)
        #expect(ss[0]["rir"]?.number == 2)
        #expect(r.counts.rirSets == 1 && r.counts.rpeSets == 0) // RIR wins over RPE
        #expect(ss[1]["failure"]?.bool == true)
        #expect(r.counts.droppedSets == 1)
        #expect(e["sg"] == nil) // its partner never arrived
    }

    // A numeric string such as "9e23" is a finite Double that passes number()
    // but is outside Int's range; Int(Double) used to trap and kill the process.
    @Test func oversizedNumericStringRepsIsClampedNotCrashed() throws {
        let huge = "999999999999999999999999"
        let rows = a([ex("4E5257DE", [set("normal", n(50), s(huge))])])
        let r = HevyImport.convert(try env([hostile(["exercises": rows])]))
        #expect(r.workouts.count == 1)
        #expect(sets(r.workouts[0])[0]["r"]?.number == 0) // benign, not a crash
        // The routine path shares the same conversion.
        let routine = o(["id": s("r1"), "title": s("Push"), "exercises": a([ex("4E5257DE", [set("normal", n(50), s(huge))])])])
        #expect(HevyImport.convert(try env([], routines: [routine])).routines.count == 1)
    }

    /// The import UI converts the four completed page collections in one go: the result must be
    /// valid backup JSON with content-derived ids, so a repeated import collides.
    @Test func uiEnvelopeConvertsToValidBackupWithStableIds() throws {
        let envelope = try env([workout], routines: [o(["id": s("r1"), "title": s("Push"),
            "exercises": a([ex("4E5257DE", [set("normal", n(50), n(10))])])])], body: [o(["date": s("2026-08-23"), "weight_kg": n(80)])])
        let kg = HevyImport.convert(envelope, options: .init(unit: .kg))
        #expect(kg.workouts.count == 1 && kg.routines.count == 1 && kg.bodyweight.count == 1)
        // The shape the view's atomic replaceState write would adopt.
        let lb = HevyImport.convert(envelope, options: .init(unit: .lb))
        let document: [String: JSONValue] = ["workouts": .array(lb.workouts), "routines": .array(lb.routines),
                                             "customEx": .array(lb.customExercises), "bodyweight": .array(lb.bodyweight), "unit": .string("lb")]
        let backup = try OpenGymBackup(raw: document)
        #expect(backup.workouts.count == 1 && backup.workouts[0].completedSetCount > 0)
        let again = HevyImport.convert(envelope, options: .init(unit: .kg))
        #expect(kg.workouts.map { $0.object?["id"]?.string ?? "" } == again.workouts.map { $0.object?["id"]?.string ?? "" })
    }
}
