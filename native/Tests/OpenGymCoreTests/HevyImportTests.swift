// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore

// Fixtures mirror frontend/src/lib/import-hevy.test.js and
// import-hevy.hostile.test.js. Every assertion describes an observed value of
// the pure conversion; there is no disk, network or UI here.

@Suite("Hevy semantic import")
struct HevyImportTests {
    // MARK: - JSON fixture helpers

    private func o(_ pairs: [String: JSONValue]) -> JSONValue { .object(pairs) }
    private func a(_ xs: [JSONValue]) -> JSONValue { .array(xs) }
    private func s(_ x: String) -> JSONValue { .string(x) }
    private func n(_ x: Double) -> JSONValue { .number(x) }
    private let N = JSONValue.null

    private var templates: [JSONValue] {
        [
            o(["id": s("3303376C"), "title": s("Elliptical Trainer"), "type": s("distance_duration"), "primary_muscle_group": s("cardio")]),
            o(["id": s("4E5257DE"), "title": s("Lat Pulldown - Close Grip (Cable)"), "type": s("weight_reps"), "primary_muscle_group": s("lats")]),
            o(["id": s("DEADBEEF"), "title": s("My Invented Landmine Twist"), "type": s("weight_reps"), "primary_muscle_group": s("abdominals")]),
            o(["id": s("99D5F10E"), "title": s("Ab Wheel"), "type": s("reps_only"), "primary_muscle_group": s("abdominals")]),
        ]
    }

    private var workout: JSONValue {
        o([
            "id": s("w1"), "title": s("Oberkörper 2"),
            "start_time": s("2026-08-25T10:10:24+00:00"),
            "end_time": s("2026-08-25T11:10:08+00:00"),
            "exercises": a([
                o(["index": n(0), "title": s("Crosstrainer"), "exercise_template_id": s("3303376C"),
                   "sets": a([o(["index": n(0), "type": s("normal"), "weight_kg": N, "reps": N,
                                 "distance_meters": n(480), "duration_seconds": n(180), "rpe": N])])]),
                o(["index": n(1), "title": s("Latzug - Enger Griff (Kabel)"), "exercise_template_id": s("4E5257DE"),
                   "sets": a([
                    o(["index": n(0), "type": s("warmup"), "weight_kg": n(25), "reps": n(15), "distance_meters": N, "duration_seconds": N, "rpe": N]),
                    o(["index": n(1), "type": s("normal"), "weight_kg": n(52), "reps": n(15), "distance_meters": N, "duration_seconds": N, "rpe": n(8)]),
                    o(["index": n(2), "type": s("normal"), "weight_kg": n(52), "reps": n(10), "distance_meters": N, "duration_seconds": N, "rpe": N]),
                   ])]),
                o(["index": n(2), "title": s("Meine Eigenkreation"), "exercise_template_id": s("DEADBEEF"),
                   "sets": a([o(["index": n(0), "type": s("normal"), "weight_kg": n(20), "reps": n(12), "distance_meters": N, "duration_seconds": N, "rpe": N])])]),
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

    // MARK: 1. deterministic ids (cyrb53 port, ground truth from import-csv.js)

    @Test func importIdMatchesUpstreamCyrb53() {
        #expect(HevyImport.importId("A", "hello") == "A19jqrdkps12")
        #expect(HevyImport.importId("A", "Hevy|DEADBEEF") == "A59ogi04vfw")
        #expect(HevyImport.importId("A", "Hevy|3303376C") == "A2a0nnek6v6d")
        #expect(HevyImport.importId("A", "") == "Awvjl67o803")
        #expect(HevyImport.importId("iw", "x") == HevyImport.importId("iw", "x"))
    }

    // MARK: 2. pinned identity tables, no title guessing

    @Test func templateMapIsPinnedAndNeverGuessesTitles() {
        #expect(HevyImport.matchTemplate("4E5257DE") == "6392")
        #expect(HevyImport.matchTemplate("3303376C") == "2141")
        #expect(HevyImport.matchTemplate("99D5F10E") == "0857")
        #expect(HevyImport.matchTemplate("DEADBEEF") == nil)
        #expect(HevyImport.matchTitle("Bench Press (Barbell)") == "0025")
        #expect(HevyImport.matchTitle("Squat (Barbell)") == "0043")
        #expect(HevyImport.matchTitle("Bench press") == nil)
        #expect(HevyImport.titleIDs.count == 297)
    }

    @Test func bodyPartNeverLeaksPrototypeNames() {
        #expect(HevyImport.bodyPart("__proto__") == "upper legs")
        #expect(HevyImport.bodyPart("constructor") == "upper legs")
        #expect(HevyImport.bodyPart("abdominals") == "waist")
        #expect(HevyImport.bodyPart("cardio") == "cardio")
    }

    // MARK: 3. date/timestamp parsing

    @Test func localWhenReadsISOTimestampsAndRejectsNonTimes() {
        #expect(HevyImport.localWhen("2026-08-25T10:10:24Z")?.day == "2026-08-25")
        #expect(HevyImport.localWhen("2026-08-25T10:10:24Z")?.ms == 36_624_000)
        #expect(HevyImport.localWhen(nil) == nil)
        #expect(HevyImport.localWhen("garbage") == nil)
        #expect(HevyImport.localWhen("2026-09-06T23:30:00")?.day == "2026-09-06")
    }

    // MARK: 4. full workout conversion (upstream WORKOUT fixture)

    @Test func mapsByTemplateIdNotLocalizedTitle() throws {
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
    }

    @Test func unmatchedTemplateBecomesOneDeterministicCustomExercise() throws {
        let r = HevyImport.convert(try env([workout]))
        let custom = entries(r.workouts[0]).first { ($0["id"]?.string ?? "").hasPrefix("im") }
        #expect(custom != nil)
        let cid = custom?["id"]?.string ?? ""
        #expect(cid == HevyImport.importId("im", "Hevy|DEADBEEF"))
        let def = r.customExercises.compactMap { $0.object }.first { $0["id"]?.string == cid }
        #expect(def?["n"]?.string == "my invented landmine twist")
        #expect(def?["bp"]?.string == "waist") // abdominals
        #expect(r.unmatchedNames.contains("My Invented Landmine Twist"))
        #expect(r.counts.matched == 2 && r.counts.created == 1)
        #expect(r.converted == false && r.fileUnit == "kg")
    }

    @Test func weightsKeepTheHundredthAndConvertIntoLb() throws {
        let w = o(["id": s("w1"), "title": s("Push"), "start_time": s("2026-08-25T10:00:00Z"), "end_time": s("2026-08-25T11:00:00Z"),
                   "exercises": a([o(["exercise_template_id": s("4E5257DE"),
                                      "sets": a([o(["type": s("normal"), "weight_kg": n(20.41), "reps": n(5)])])])])])
        let kg = HevyImport.convert(try env([w]), options: .init(unit: .kg))
        let lb = HevyImport.convert(try env([w]), options: .init(unit: .lb))
        #expect(sets(kg.workouts[0])[0]["w"]?.number == 20.41)
        #expect(sets(lb.workouts[0])[0]["w"]?.number == 45) // 20.41 kg is 45 lb
        #expect(lb.converted == true && kg.converted == false)
    }

    @Test func twoSessionsOnOneLocalDayStayApart() throws {
        let exCardio = a([o(["exercise_template_id": s("3303376C"),
                            "sets": a([o(["type": s("normal"), "distance_meters": n(480), "duration_seconds": n(180)])])])])
        let exWeights = a([o(["exercise_template_id": s("4E5257DE"),
                             "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(10)])])])])
        let am = o(["id": s("a"), "title": s("AM"), "start_time": s("2026-08-25T10:00:00Z"), "end_time": s("2026-08-25T11:00:00Z"), "exercises": exCardio])
        let pm = o(["id": s("b"), "title": s("PM"), "start_time": s("2026-08-25T18:00:00Z"), "end_time": s("2026-08-25T19:00:00Z"), "exercises": exWeights])
        let r = HevyImport.convert(try env([am, pm]))
        #expect(r.workouts.count == 2)
        #expect(r.workouts.map { $0.object?["name"]?.string ?? "" } == ["AM", "PM"])
        #expect(r.workouts[0].object?["id"]?.string != r.workouts[1].object?["id"]?.string)
        let again = HevyImport.convert(try env([am, pm]))
        #expect(r.workouts.map { $0.object?["id"]?.string ?? "" } == again.workouts.map { $0.object?["id"]?.string ?? "" })
    }

    @Test func sessionEndingPastMidnightKeepsItsLength() throws {
        let late = o(["id": s("w1"), "start_time": s("2026-09-06T23:30:00Z"), "end_time": s("2026-09-07T00:20:00Z"),
                      "exercises": a([o(["exercise_template_id": s("4E5257DE"),
                                         "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(5)])])])])])
        let w = HevyImport.convert(try env([late])).workouts[0]
        #expect(w.object?["d"]?.string == "2026-09-06")
        #expect((w.object?["end"]?.number ?? 0) - (w.object?["start"]?.number ?? 0) == 50 * 60_000)
    }

    // MARK: 5. structured preview (union of toggleable parts)

    @Test func previewCountsAnExerciseInBothPartsOnce() throws {
        let exercises: [JSONValue] = [
            o(["title": s("Lat Pulldown - Close Grip (Cable)"), "exercise_template_id": s("4E5257DE"), "superset_id": N,
               "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(10)])])]),
            o(["title": s("Lying Neck Rotation"), "exercise_template_id": s("my-own-template"), "superset_id": N,
               "sets": a([o(["type": s("normal"), "weight_kg": n(2), "reps": n(15)])])]),
        ]
        let w = o(["id": s("w1"), "title": s("Neck"), "start_time": s("2026-01-12T10:00:00Z"), "end_time": s("2026-01-12T11:00:00Z"), "exercises": a(exercises)])
        let rt = o(["id": s("r1"), "title": s("Neck"), "exercises": a(exercises)])
        let e = try env([w], routines: [rt])
        let p = HevyImport.preview(e)
        #expect(p.matched == 1 && p.created == 1)
        #expect(p.templateCount == 4 && p.workoutItems == 1 && p.routineItems == 1)
        #expect(p.from == "2026-01-12" && p.to == "2026-01-12")
        #expect(HevyImport.preview(e, options: .init(workouts: false)).matched == 1)
        let none = HevyImport.preview(e, options: .init(workouts: false, routines: false))
        #expect(none.matched == 0 && none.created == 0)
    }

    // MARK: 6. routine mapping + superset adjacency

    @Test func routineConfigsKeepSupersetAdjacency() throws {
        let routine: JSONValue = o([
            "id": s("r1"), "title": s("Oberkörper 2"),
            "exercises": a([
                o(["title": s("Crosstrainer"), "exercise_template_id": s("3303376C"), "superset_id": N,
                   "sets": a([o(["type": s("normal"), "weight_kg": N, "reps": N, "distance_meters": n(480), "duration_seconds": n(180)])])]),
                o(["title": s("Latzug"), "exercise_template_id": s("4E5257DE"), "superset_id": n(1),
                   "sets": a([
                    o(["type": s("warmup"), "weight_kg": n(25), "reps": n(15)]),
                    o(["type": s("normal"), "weight_kg": n(52), "reps": n(15)]),
                    o(["type": s("normal"), "weight_kg": n(52), "reps": n(12)]),
                    o(["type": s("normal"), "weight_kg": n(52), "reps": n(10)]),
                   ])]),
                o(["title": s("Row partner"), "exercise_template_id": s("914F3A96"), "superset_id": n(1),
                   "sets": a([o(["type": s("normal"), "weight_kg": n(20), "reps": n(12)]), o(["type": s("normal"), "weight_kg": n(20), "reps": n(12)])])]),
            ]),
        ])
        let r = HevyImport.convert(try env([], routines: [routine]))
        #expect(r.routines.count == 1)
        let cfg = r.routines[0].object!
        #expect(cfg["name"]?.string == "Oberkörper 2")
        let ex = (cfg["ex"]?.array ?? []).compactMap { $0.object }
        #expect(ex.count == 3)
        #expect(ex[0]["id"]?.string == "2141" && ex[0]["min"]?.number == 3)
        #expect(ex[1]["id"]?.string == "6392" && ex[1]["sets"]?.number == 3 && ex[1]["reps"]?.number == 15)
        #expect(ex[1]["weight"]?.number == 52 && ex[1]["warmupSets"]?.number == 1)
        #expect(ex[2]["id"]?.string == "0327")
        #expect(ex[1]["sg"]?.string != nil && ex[1]["sg"]?.string == ex[2]["sg"]?.string)
        #expect(ex[0]["sg"] == nil) // its superset_id was null
    }

    @Test func singletonSupersetPartnerIsDropped() throws {
        let r = o(["id": s("r1"), "title": s("Push"), "exercises": a([
            o(["exercise_template_id": s("4E5257DE"), "superset_id": s("ghost"), "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(5)])])]),
            o(["exercise_template_id": s("DEADBEEF"), "superset_id": s("x"), "sets": a([o(["type": s("normal"), "weight_kg": n(2), "reps": n(5)])])]),
            o(["exercise_template_id": s("DEADBEEF"), "superset_id": s("x"), "sets": a([o(["type": s("normal"), "weight_kg": n(2), "reps": n(5)])])]),
        ])])
        let ex = HevyImport.convert(try env([], routines: [r])).routines[0].object!["ex"]!.array!.compactMap { $0.object }
        #expect(ex[0]["sg"] == nil)          // no adjacent partner
        #expect(ex[1]["sg"]?.string != nil && ex[1]["sg"]?.string == ex[2]["sg"]?.string)
    }

    // MARK: 7. bodyweight

    @Test func bodyweightSkipsUndatedOrNonPositiveWeights() throws {
        let body: [JSONValue] = [
            o(["date": s("2026-08-23"), "weight_kg": n(83.2), "created_at": s("2026-08-23T18:22:48.070Z")]),
            o(["date": n(12345), "weight_kg": n(80)]),
            o(["date": s("garbage"), "weight_kg": n(80)]),
            o(["date": s("2024-03-08"), "weight_kg": n(-1)]),
            o(["date": s("2024-03-09"), "weight_kg": n(0)]),
            o(["date": s("2024-03-11T09:00:00Z"), "weight_kg": s("80.5"), "created_at": s("garbage")]),
            o([:]),
        ]
        let bw = HevyImport.convert(try env([], body: body)).bodyweight
        #expect(bw.count == 2)
        let target = bw.compactMap { $0.object }.first { $0["d"]?.string == "2024-03-11" }
        #expect(target?["w"]?.number == 80.5)
        let stamp = target?["t"]?.number
        #expect(stamp != nil)
        #expect(stamp.map { $0.isFinite } == true) // invalid created_at -> finite fallback
    }

    @Test func bodyweightKeepsHundredthInEitherUnitAndLastReadingOfADayWins() throws {
        let m = o(["date": s("2026-08-23"), "weight_kg": n(83.25)])
        let kg = HevyImport.convert(try env([], body: [m])).bodyweight[0]
        let lb = HevyImport.convert(try env([], body: [m]), options: .init(unit: .lb)).bodyweight[0]
        #expect(kg.object?["w"]?.number == 83.25)
        #expect(lb.object?["w"]?.number == 183.53)
        let two: [JSONValue] = [o(["date": s("2024-03-07"), "weight_kg": n(80)]), o(["date": s("2024-03-07"), "weight_kg": n(81)])]
        let r = HevyImport.convert(try env([], body: two)).bodyweight
        #expect(r.count == 1 && r[0].object?["w"]?.number == 81)
    }

    // MARK: 8. hostile workout fields

    private func hostile(_ extra: [String: JSONValue]) -> JSONValue {
        var base: [String: JSONValue] = [
            "id": s("w1"), "title": s("Push"), "start_time": s("2024-03-07T12:00:00Z"), "end_time": s("2024-03-07T13:00:00Z"),
            "exercises": a([o(["exercise_template_id": s("4E5257DE"), "title": s("Latzug"),
                               "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(5)])])])]),
        ]
        for (k, v) in extra { base[k] = v }
        return o(base)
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
        let noMeasure = a([o(["exercise_template_id": s("4E5257DE"), "sets": a([o(["type": s("normal"), "weight_kg": N, "reps": N])])])])
        let r = HevyImport.convert(try env([hostile(["exercises": noMeasure])]))
        #expect(r.workouts.isEmpty)
        #expect(r.customExercises.isEmpty && r.counts.created == 0) // resolve ran, but nothing landed
    }

    @Test func numbersThatAreNotNumbersAreHandled() throws {
        let numeric = a([o(["exercise_template_id": s("4E5257DE"),
                            "sets": a([o(["type": s("normal"), "weight_kg": s("52.5"), "reps": s("5")])])])])
        let set = sets(HevyImport.convert(try env([hostile(["exercises": numeric])])).workouts[0])[0]
        #expect(set["w"]?.number == 52.5 && set["r"]?.number == 5)
        let badRpe = a([o(["exercise_template_id": s("4E5257DE"),
                           "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(5), "rpe": s("abc")])])])])
        #expect(HevyImport.convert(try env([hostile(["exercises": badRpe])])).counts.rpeSets == 0)
        let capRpe = a([o(["exercise_template_id": s("4E5257DE"),
                           "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(5), "rpe": n(1e9)])])])])
        let capped = sets(HevyImport.convert(try env([hostile(["exercises": capRpe])])).workouts[0])[0]
        #expect(capped["rpe"]?.number == 10)
        // A non-finite distance would otherwise divide into NaN speed.
        let timed = a([o(["exercise_template_id": s("4E5257DE"),
                          "sets": a([o(["type": s("normal"), "weight_kg": N, "reps": N, "duration_seconds": n(600), "distance_meters": s("abc")])])])])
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
        let w = hostile(["exercises": a([o(["exercise_template_id": s("ZZZ1"),
                                            "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(5)])])])])])
        let r = HevyImport.convert(try env([w], tpl))
        #expect(r.customExercises.count == 1)
        #expect(r.customExercises[0].object?["bp"]?.string == "upper legs")
    }

    @Test func priorCustomKeepsOneIdInsteadOfInventingAnother() throws {
        let w = hostile(["exercises": a([o(["exercise_template_id": s("DEADBEEF"),
                                            "sets": a([o(["type": s("normal"), "weight_kg": n(20), "reps": n(12)])])])])])
        let existing = o(["id": s("cu1"), "n": s("my invented landmine twist"), "bp": s("waist")])
        let r = HevyImport.convert(try env([w]), options: .init(customExercises: [existing]))
        #expect(entries(r.workouts[0])[0]["id"]?.string == "cu1")
        #expect(r.customExercises.isEmpty)
    }

    // MARK: 9. set field mapping: drops, RIR, failure

    @Test func dropSetsRirAndFailureAreMapped() throws {
        let setRows: [JSONValue] = [
            o(["type": s("normal"), "weight_kg": n(60), "reps": n(8), "rir": n(2)]),
            o(["type": s("dropset"), "weight_kg": n(40), "reps": n(6)]),
            o(["type": s("failure"), "weight_kg": n(50), "reps": n(5)]),
        ]
        let w = hostile(["exercises": a([o(["exercise_template_id": s("4E5257DE"), "superset_id": n(7), "sets": a(setRows)])])])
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

    // MARK: 10. pagination envelope parsing + hostile rejection

    @Test func envelopeRejectsWrongTypesScalarsAndOversize() throws {
        let good = "{\"exercise_templates\":[],\"workouts\":[],\"routines\":[],\"body_measurements\":[]}"
        #expect(try HevyImport.parseEnvelope(Data(good.utf8)).workouts.isEmpty)
        for bad in ["{\"workouts\":\"abc\"}", "{\"workouts\":[4]}", "null", "{\"workouts\":null}",
                    "{\"workouts\":[{}],\"exercise_templates\":{\"a\":1}}"] {
            #expect(throws: (any Error).self) { try HevyImport.parseEnvelope(Data(bad.utf8)) }
        }
        #expect(throws: (any Error).self) {
            try HevyImport.parseEnvelope(Data(repeating: 0x41, count: HevyImport.maxPayloadBytes + 1))
        }
        #expect(throws: (any Error).self) {
            try HevyImport.envelope(templates: [], workouts: [n(4)], routines: [], bodyMeasurements: [])
        }
    }

    @Test func paginationParityAndCompletion() throws {
        let p1 = try HevyImport.parsePage(Data("{\"page\":1,\"page_count\":2,\"workouts\":[{\"id\":\"w\"}]}".utf8), resource: .workouts, page: 1)
        #expect(p1.pageCount == 2 && p1.items.count == 1)
        let p2 = try HevyImport.parsePage(Data("{\"page\":2,\"page_count\":2,\"workouts\":[]}".utf8), resource: .workouts, page: 2)
        let c = try HevyImport.assemble([p1, p2], resource: .workouts)
        #expect(c.complete && c.items.count == 1)
        #expect(throws: (any Error).self) { try HevyImport.assemble([p2, p1], resource: .workouts) }
        for early in ["{\"page_count\":2,\"workouts\":[]}", "{\"page_count\":1,\"workouts\":[4]}"] {
            #expect(throws: (any Error).self) {
                try HevyImport.parsePage(Data(early.utf8), resource: .workouts, page: 1)
            }
        }
    }

    // MARK: 11. event/workout mapping

    @Test func workoutEventsMapToWorkoutsAndTombstonesAreDropped() throws {
        let events: [JSONValue] = [
            o(["type": s("create"), "workout": workout]),
            o(["type": s("delete"), "workout": o(["id": s("gone")])]),
            s("scalar"), N,
            o(["type": s("update"), "start_time": s("2026-01-01T10:00:00Z"),
               "exercises": a([o(["exercise_template_id": s("4E5257DE"),
                                  "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(5)])])])])]),
        ]
        let mapped = HevyImport.mapWorkoutEvents(events)
        #expect(mapped.count == 2)
        let r = HevyImport.convert(try env(mapped))
        #expect(r.workouts.count == 2)
        // The full envelope path also folds workout_events into workouts.
        let json = "{\"workout_events\":[{\"type\":\"create\",\"workout\":{\"id\":\"w9\",\"start_time\":\"2026-01-12T10:00:00Z\",\"exercises\":[{\"exercise_template_id\":\"4E5257DE\",\"sets\":[{\"type\":\"normal\",\"weight_kg\":50,\"reps\":10}]}]}}]}"
        let e = try HevyImport.parseEnvelope(Data(json.utf8))
        #expect(e.workouts.count == 1)
        #expect(HevyImport.convert(e).workouts.count == 1)
    }

    // MARK: 12. conversion is pure and produces valid openGym workout JSON

    // MARK: 13. hostile numeric strings never abort the process

    // A numeric string such as "9e23" is a finite Double that passes number()
    // but is outside Int's range; Int(Double) used to trap and kill the process.
    @Test func oversizedNumericStringRepsIsClampedNotCrashed() throws {
        let huge = "999999999999999999999999"
        let ex = a([o(["exercise_template_id": s("4E5257DE"),
                       "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": s(huge)])])])])
        let r = HevyImport.convert(try env([hostile(["exercises": ex])]))
        #expect(r.workouts.count == 1)
        #expect(sets(r.workouts[0])[0]["r"]?.number == 0) // benign, not a crash
        // The routine path shares the same conversion.
        let routine = o(["id": s("r1"), "title": s("Push"),
                         "exercises": a([o(["exercise_template_id": s("4E5257DE"),
                                            "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": s(huge)])])])])])
        #expect(HevyImport.convert(try env([], routines: [routine])).routines.count == 1)
    }

    @Test func convertedWorkoutsValidateAsBackupWorkouts() throws {
        let r = HevyImport.convert(try env([workout]))
        for w in r.workouts {
            let backup = try OpenGymBackup(raw: ["workouts": .array([w])])
            #expect(backup.workouts.count == 1)
            #expect(backup.workouts[0].completedSetCount > 0)
        }
    }

    // MARK: 14. UI-facing conversion entry point (four paginated lists -> state)

    /// The import UI builds its envelope from the four completed page collections
    /// and converts with Options derived from the local profile. This is the same
    /// pure seam the view calls; the resulting workouts must be valid backup JSON,
    /// local unit must drive the kg->lb conversion, and content-derived ids must
    /// be stable so a repeated import collides (the view rejects duplicate ids).
    @Test func uiEnvelopeConvertsToValidBackupWithStableIds() throws {
        let routine = o(["id": s("r1"), "title": s("Push"),
                         "exercises": a([o(["exercise_template_id": s("4E5257DE"),
                                            "sets": a([o(["type": s("normal"), "weight_kg": n(50), "reps": n(10)])])])])])
        let body = o(["date": s("2026-08-23"), "weight_kg": n(80)])
        let envelope = try HevyImport.envelope(templates: templates, workouts: [workout], routines: [routine], bodyMeasurements: [body])
        #expect(envelope.templateCount == 4)

        let kg = HevyImport.convert(envelope, options: .init(unit: .kg))
        let lb = HevyImport.convert(envelope, options: .init(unit: .lb))
        #expect(kg.workouts.count == 1 && kg.routines.count == 1 && kg.bodyweight.count == 1)
        #expect(kg.converted == false && lb.converted == true)

        // Every converted workout must pass the repository's backup validation,
        // in the same shape the view's atomic replaceState write would adopt.
        let document: [String: JSONValue] = ["workouts": .array(lb.workouts), "routines": .array(lb.routines),
                                             "customEx": .array(lb.customExercises), "bodyweight": .array(lb.bodyweight), "unit": .string("lb")]
        let backup = try OpenGymBackup(raw: document)
        #expect(backup.workouts.count == 1 && backup.workouts[0].completedSetCount > 0)

        // Deterministic ids: importing the same account twice yields the same
        // workout ids, so the view's duplicate-id guard stops a silent rewrite.
        let again = HevyImport.convert(envelope, options: .init(unit: .kg))
        #expect(kg.workouts.map { $0.object?["id"]?.string ?? "" } == again.workouts.map { $0.object?["id"]?.string ?? "" })
        #expect(Set(kg.workouts.map { $0.object?["id"]?.string ?? "" }).count == kg.workouts.count)
    }
}
