// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore

// Transcribes the fixtures of frontend/src/lib/pyramid.test.js and the warm-up/volume/bar/
// plate/dumbbell tests. Every expectation is the upstream JS result, verified with node.
struct WarmupPyramidTests {
    private let PYR: [JSONValue] = [.number(12), .number(8), .number(6), .string("max"), .number(12)]
    private func cfg(_ extra: [String: JSONValue] = [:]) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string("0025"), "mode": .string("reps"),
                                      "sets": .number(5), "reps": .number(12),
                                      "weight": .number(0), "pyramid": .array(PYR)]
        for (k, v) in extra { o[k] = v }
        return .object(o)
    }
    private func arr(_ rest: [Double]) -> JSONValue { .array(rest.map { .number($0) }) }
    /// The weights of the warm-ups `Warmup.build` puts in front of one work row.
    private func ramp(_ work: Double, _ reps: Double, _ sets: Double,
                      step: JSONValue = .number(2.5), floor: Double = 0, assisted: Bool = false) -> [Double] {
        let rows = Warmup.build(work: [.object(["w": .number(work), "r": .number(reps)])],
                                cfg: .object(["reps": .number(reps), "warmupSets": .number(sets)]),
                                step: step, floor: floor, assisted: assisted)
        return rows.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 }
    }

    // pyramid.test.js — isPyramid / normalizePyramid
    @Test func pyramidToggleAndNormalization() {
        #expect(Pyramid.isPyramid(cfg()))
        #expect(!Pyramid.isPyramid(.object(["mode": .string("reps"), "sets": .number(3), "reps": .number(10)])))
        #expect(!Pyramid.isPyramid(cfg(["pyramid": .array([])])))
        #expect(!Pyramid.isPyramid(cfg(["mode": .string("time"), "sec": .number(45)])))
        #expect(!Pyramid.isPyramid(nil))
        #expect(Pyramid.normalize(.array([.number(12), .number(8), .number(6), .string("max"), .number(12)])) == PYR)
        #expect(Pyramid.normalize(.array([.number(7.6), .number(0), .number(-3), .string("5")])) == [.number(8), .number(1), .number(1), .number(5)])
        // JS Number(null) is 0 and Number.isFinite(0) is true; Number("abc") is NaN.
        #expect(Pyramid.normalize(.array([.number(10), .string("abc"), .null, .string("max")])) == [.number(10), .number(1), .string("max")])
        #expect(Pyramid.normalize(.array([.number(11), .number(8), .string("max"), .number(1)]), stride: 2) == [.number(12), .number(8), .string("max"), .number(2)])
        #expect(Pyramid.normalize(.array(Array(repeating: .number(8), count: 14))).count == 10)
        #expect(Pyramid.normalize(.string("12-8-6")).isEmpty)
        #expect(Pyramid.normalize(nil).isEmpty)
    }

    // pyramid.test.js — flat, label, targetAt
    @Test func pyramidFlatLabelAndTarget() {
        let b = Pyramid.flat(from: [.string("max"), .number(6), .number(4)])
        #expect(b.sets == 3 && b.reps == 6)
        let c = Pyramid.flat(from: [.string("max"), .string("max")])
        #expect(c.sets == 2 && c.reps == 10)
        #expect(Pyramid.label(PYR) == "12 · 8 · 6 · Max · 12")
        #expect(Pyramid.target(at: 0, in: PYR) == .number(12))
        #expect(Pyramid.target(at: 3, in: PYR) == .string("max"))
        #expect(Pyramid.target(at: 5, in: PYR) == .number(12))
    }

    // pyramid.test.js — rest and weight per set
    @Test func pyramidRestAndWeightPerSet() {
        let target = cfg(["pyramidRest": arr([60, 90, 180, 120, 0])])
        let rows: [JSONValue] = [.object(["w": .number(30), "r": .number(5), "phase": .string("warmup")])]
            + Array(repeating: JSONValue.object(["r": .number(12)]), count: 6)
        // i indexes rows, warm-ups included: the warm-up row and a row past the end earn nothing.
        for (i, rest) in [(1, 60.0), (3, 180.0), (5, 0.0), (0, 0.0), (6, 0.0)] {
            #expect(Pyramid.restFor(target: target, rows: rows, i: i) == rest)
        }
        #expect(Pyramid.restFor(target: cfg(["pyramidRest": arr([60, 90])]),
                                rows: [.object(["r": .number(1)]), .object(["r": .number(1)]), .object(["r": .number(1)])], i: 2) == 90)
        #expect(Pyramid.restFor(target: cfg(), rows: rows, i: 1) == 0)
        #expect(Pyramid.restFor(target: .object(["mode": .string("reps"), "sets": .number(3), "reps": .number(10), "pyramidRest": arr([60])]),
                                rows: [.object(["r": .number(10)])], i: 0) == 0)

        let wcfg = cfg(["pyramidWeight": arr([40, 50, 60, 0, 40])])
        #expect(Pyramid.weight(at: 1, in: wcfg) == 50)
        #expect(Pyramid.weight(at: 3, in: wcfg) == 0)
        #expect(Pyramid.weight(at: 7, in: wcfg) == 40)
        #expect(Pyramid.weight(at: 0, in: cfg()) == 0)
        #expect(Pyramid.weight(at: 0, in: .object(["mode": .string("reps"), "sets": .number(3), "reps": .number(10), "pyramidWeight": arr([40])])) == 0)
    }

    // warmup-invariants.test.js — volume, ramp never outweighs work
    @Test func volumeExcludesWarmupsAndRampNeverOutweighsWork() {
        let w: JSONValue = .object(["entries": .array([
            .object(["id": .string("bench"), "sets": .array([
                .object(["w": .number(50), "r": .number(5), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)]),
                .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
            ])])])])
        #expect(Volume.workout(w) == 500)
        let heavy: JSONValue = .object(["entries": .array([
            .object(["id": .string("b"), "sets": .array([
                .object(["w": .number(200), "r": .number(10), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)])])])])])
        #expect(Volume.workout(heavy) == 0)

        // A hand-edited warm-up above the work weight stays, but the new row does not copy it.
        let above: [JSONValue] = [.object(["warmup": .bool(true), "phase": .string("warmup"), "w": .number(120), "r": .number(5)]),
                                  .object(["w": .number(100), "r": .number(5)])]
        let out = Warmup.insert(rows: above, mode: "reps", cfg: .object(["reps": .number(5)]), step: .number(2.5))
        #expect(out.map { $0.object?["w"]?.number ?? 0 } == [120, 100, 100])
        #expect(out[1].object?["phase"]?.string == "warmup")
        // A normal ramp when the previous warm-up is below the work weight.
        let below: [JSONValue] = [.object(["warmup": .bool(true), "phase": .string("warmup"), "w": .number(50), "r": .number(5)]),
                                  .object(["w": .number(100), "r": .number(5)])]
        let out2 = Warmup.insert(rows: below, mode: "reps", cfg: .object(["reps": .number(5)]), step: .number(2.5))
        #expect(out2.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [50, 75])
    }

    // warmup-invariants.test.js — unilateral warm-ups split per side
    @Test func unilateralWarmupsSplitPerSide() {
        let one: [JSONValue] = [.object(["w": .number(100), "r": .number(12), "done": .bool(false)])]
        let limb: JSONValue = .object(["w": .number(50), "r": .number(6), "done": .bool(false)])
        let side = Warmup.insert(rows: one, mode: "reps", cfg: .object(["reps": .number(12), "side": .bool(true)]), step: .number(2.5))
        #expect(side[0] == .object(["w": .number(50), "r": .number(12), "done": .bool(false), "phase": .string("warmup"),
                                    "warmup": .bool(true), "sides": .object(["L": limb, "R": limb])]))
        let straight = Warmup.insert(rows: one, mode: "reps", cfg: .object(["reps": .number(12)]), step: .number(2.5))
        #expect(straight[0] == .object(["w": .number(50), "r": .number(12), "done": .bool(false),
                                         "phase": .string("warmup"), "warmup": .bool(true)]))
        // A per-side flag on a timed hold or cardio does not split.
        let hold = Warmup.insert(rows: [.object(["sec": .number(45), "w": .number(40)])], mode: "time", cfg: .object(["sec": .number(45), "side": .bool(true)]), step: .number(2.5))
        #expect(hold[0].object?["sides"] == nil)
        let cardio = Warmup.insert(rows: [.object(["min": .number(20), "speed": .number(10)])], mode: "cardio", cfg: .object(["min": .number(20), "speed": .number(10), "side": .bool(true)]), step: .number(2.5))
        #expect(cardio[0].object?["sides"] == nil)

        // buildSets prepends per-side warm-ups that ramp per side toward the work weight.
        let workSide = { (w: Double) -> JSONValue in
            var r: [String: JSONValue] = ["w": .number(w), "r": .number(16), "done": .bool(false)]
            let s: [String: JSONValue] = ["w": .number(w), "r": .number(8), "done": .bool(false)]
            r["sides"] = .object(["L": .object(s), "R": .object(s)])
            return .object(r)
        }
        let cfgSide: JSONValue = .object(["mode": .string("reps"), "sets": .number(2), "reps": .number(16), "weight": .number(100), "warmupSets": .number(2), "side": .bool(true)])
        let warm = Warmup.build(work: [workSide(100), workSide(100)], cfg: cfgSide, step: .number(2.5)).filter { Warmup.isWarmup($0) }
        #expect(warm.count == 2)
        for row in warm {
            let L = row.object?["sides"]?.object?["L"]?.object
            let R = row.object?["sides"]?.object?["R"]?.object
            #expect(L?["w"]?.number == R?["w"]?.number)
            #expect((L?["r"]?.number ?? 0) + (R?["r"]?.number ?? 0) == 16)
        }
        #expect(warm.map { $0.object?["w"]?.number ?? 0 } == [50, 75])
    }

    // warmup-seed.test.js — work sets are not seeded from warm-up rows
    @Test func warmupRowsDoNotSeedWorkWeights() {
        // The seeded work weight comes from history's work rows, never the warm-up ramp rows.
        let sets: [JSONValue] = [
            .object(["w": .number(50), "r": .number(5), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)]),
            .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
        ]
        #expect(sets.filter { !Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [100])
        // A legacy warmup boolean (no phase) is still a warm-up.
        #expect(Volume.isWarmup(.object(["warmup": .bool(true)])))
        #expect(!Volume.isWarmup(.object(["phase": .string("work"), "warmup": .bool(true)])))
    }

    // volume-warmups.test.js — the switch, sessionVolume, lifetimeVolume
    @Test func warmupVolumeSwitch() {
        let warm = { (w: Double, r: Double, done: Bool) -> JSONValue in
            .object(["w": .number(w), "r": .number(r), "done": .bool(done), "phase": .string("warmup"), "warmup": .bool(true)])
        }
        let work: (Double, Double) -> JSONValue = { .object(["w": .number($0), "r": .number($1), "done": .bool(true)]) }
        let entry: JSONValue = .object([
            "id": .string("0025"),
            "sets": .array([warm(20, 10, true), warm(40, 5, true), warm(60, 3, false), work(60, 5), work(60, 5)]),
        ])
        let session: JSONValue = .object(["d": .string("2026-10-01"), "entries": .array([entry]), "vol": .number(600)])
        #expect(Volume.workout(session) == 600)
        #expect(Volume.workout(session, warmups: true) == 1000)
        #expect(!Volume.countsWarmups(.object([:])))
        #expect(Volume.countsWarmups(.object(["volumeWarmups": .bool(true)])))
        #expect(Volume.session(session, state: .object(["volumeWarmups": .bool(false)])) == 600)
        #expect(Volume.session(session, state: .object(["volumeWarmups": .bool(true)])) == 1000)
        // A legacy record without entries keeps its cached number either way; nothing cached is 0.
        #expect(Volume.session(.object(["vol": .number(1234)]), state: .object(["volumeWarmups": .bool(true)])) == 1234)
        #expect(Volume.session(.object([:]), state: .object(["volumeWarmups": .bool(true)])) == 0)
        // A per-side warm-up counts each side, as a work set does.
        let perSide: [String: JSONValue] = ["L": .object(["w": .number(10), "r": .number(5), "done": .bool(true)]),
                                            "R": .object(["w": .number(12), "r": .number(5), "done": .bool(true)])]
        let perSideW: JSONValue = .object(["entries": .array([
            .object(["id": .string("0025"), "sets": .array([
                .object(["w": .number(0), "r": .number(0), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true), "sides": .object(perSide)]),
            ])])])])
        #expect(Volume.workout(perSideW, warmups: true) == 110)
        #expect(Volume.workout(perSideW) == 0)
    }

    // warm-up generation — percentage ramp (50 / 75 / 87.5%), floor, dumbbell grid
    @Test func percentageRampBarFloorAndOwnedBellGrid() {
        // The halving ramp is the percentage table: 50%, 75%, 87.5% of the working weight.
        #expect(ramp(100, 5, 3) == [50, 75, 87.5])
        // Beyond MAX_PLANNED_WARMUPS = 5 a warm-up is its own workout.
        #expect(ramp(100, 5, 9).count == 5)
        // Rounding DOWN to a loadable step: 100/2 with a 2.5 grid is 50, 75/2 is 37.5 -> 37.5.
        #expect(ramp(101, 5, 2) == [50, 75])
        // Never under the barFloor: a 45 lb bar clamps a ramp that would fall below it.
        #expect(ramp(55, 5, 2, floor: 45) == [45, 50])
        // The owned dumbbell grid snaps the ramp to the heaviest bell under the rung.
        let rack = [3, 6, 8, 9, 11, 13, 15, 17, 18, 19, 21, 24].map { JSONValue.number($0) }
        #expect(ramp(21, 8, 1, step: .array(rack)) == [9])
        // Assisted machines ramp from MORE help (1.5x the work weight, halving down, rounded up).
        #expect(ramp(40, 8, 1, assisted: true) == [60])
    }
}

// routineWorkout generation (repository-level regression)
extension WarmupPyramidTests {
    private func repository() throws -> WorkoutRepository {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return try WorkoutRepository(fileURL: directory.appendingPathComponent("state.json"))
    }

    /// A pyramid produces one row per target (numbers, "max" included), planned per-set
    /// weights and rests, and the requested warm-ups ramp toward the work weight.
    @Test func routineWorkoutBuildsPyramidAndWarmupRamp() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let cfg: [String: JSONValue] = [
            "id": .string("bench"), "mode": .string("reps"), "sets": .number(5), "reps": .number(12), "weight": .number(100),
            "pyramid": .array([.number(12), .number(8), .number(6), .string("max"), .number(12)]),
            "pyramidWeight": .array([.number(60), .number(70), .number(80), .number(0), .number(60)]),
            "pyramidRest": .array([.number(60), .number(90), .number(120), .number(0), .number(60)]),
            "warmupSets": .number(2),
        ]
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "name": .string("Push"), "ex": .array([.object(cfg)])])
        try repo.startRoutine(id: "r")
        let entry = repo.state.backup.active!.entries[0]
        let rows = entry.sets
        // 2 ramped warm-ups followed by the 5 pyramid work rows.
        let warm = rows.filter(\.isWarmup)
        let work = rows.filter { !$0.isWarmup }
        #expect(warm.count == 2)
        #expect(work.count == 5)
        // Ramp toward the first work set's planned weight (60): 50% = 30, 75% = 45.
        #expect(warm.map { $0.weight ?? 0 } == [30, 45])
        // Numeric targets are the plan targets; "max" opens at 0 reps and is flagged.
        #expect(work.map { $0.raw["r"]?.number ?? -1 } == [12, 8, 6, 0, 12])
        #expect(work.map { $0.raw["max"]?.bool == true } == [false, false, false, true, false])
        // Planned per-set weights; a 0 plan falls back to the flat weight.
        #expect(work.map { $0.weight ?? 0 } == [60, 70, 80, 100, 60])
        // pyramidRest is per work set; a 0 falls back to the exercise rest (none here).
        #expect(work.map { $0.raw["restSec"]?.number ?? 0 } == [60, 90, 120, 0, 60])
        // The target keeps the pyramid plan for later grading.
        #expect(entry.raw["target"]?.object?["pyramid"]?.array?.count == 5)
        // It persists through a reload (a real repository transaction).
        #expect(try WorkoutRepository(fileURL: repo.fileURL).state == repo.state)
    }

    /// Warm-ups alone on a flat (non-pyramid) plan ramp from the empty bar floor.
    @Test func routineWorkoutBuildsExplicitWarmupsOnFlatPlan() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let cfg: [String: JSONValue] = [
            "id": .string("squat"), "mode": .string("reps"), "eq": .string("barbell"),
            "sets": .number(3), "reps": .number(5), "weight": .number(100), "warmupSets": .number(3),
        ]
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "ex": .array([.object(cfg)])])
        try repo.startRoutine(id: "r")
        let rows = repo.state.backup.active!.entries[0].sets
        #expect(rows.filter(\.isWarmup).map { $0.weight ?? 0 } == [50, 75, 87.5])
        #expect(rows.filter { !$0.isWarmup }.map { $0.weight ?? 0 } == [100, 100, 100])
        #expect(rows.filter { !$0.isWarmup }.map { $0.raw["r"]?.number ?? 0 } == [5, 5, 5])
    }

    /// Genuinely unsupported extra-row structures stay an explicit refusal, never a flat plan.
    @Test func routineWorkoutStillRejectsComplexStructures() throws {
        func rejects(_ extra: [String: JSONValue]) throws {
            let repo = try repository()
            defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
            var cfg: [String: JSONValue] = ["id": .string("x"), "sets": .number(2), "reps": .number(8)]
            cfg.merge(extra) { _, new in new }
            try repo.upsert(collection: "routines", item: ["id": .string("r"), "ex": .array([.object(cfg)])])
            let before = repo.state
            #expect(throws: GymError.self) { try repo.startRoutine(id: "r") }
            #expect(repo.state == before)
        }
        // Drop-set / rest-pause and back-off generate extra rows with their own builders.
        try rejects(["intensifier": .object(["type": .string("dropset"), "count": .number(2)])])
        try rejects(["backoff": .bool(true)])
        // A legacy explicit warm-up array needs its own row builder; refuse it.
        try rejects(["warmup": .array([.object(["weight": .number(40), "reps": .number(8)])])])
        // A malformed pyramid that is not a list cannot be interpreted.
        try rejects(["pyramid": .string("12-8-6")])
    }
}
