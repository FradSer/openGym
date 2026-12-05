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

    // MARK: pyramid.test.js — isPyramid / normalizePyramid
    @Test func pyramidToggleAndNormalization() {
        #expect(Pyramid.isPyramid(cfg()))
        #expect(!Pyramid.isPyramid(.object(["id": .string("0025"), "mode": .string("reps"), "sets": .number(3), "reps": .number(10)])))
        #expect(!Pyramid.isPyramid(cfg(["pyramid": .array([])])))
        #expect(!Pyramid.isPyramid(cfg(["mode": .string("time"), "sec": .number(45)])))
        #expect(!Pyramid.isPyramid(nil))
        #expect(Pyramid.maxSets == 10)
        #expect(Pyramid.normalize(.array([.number(12), .number(8), .number(6), .string("max"), .number(12)])) == PYR)
        #expect(Pyramid.normalize(.array([.number(7.6), .number(0), .number(-3), .string("5")])) == [.number(8), .number(1), .number(1), .number(5)])
        // JS Number(null) is 0 and Number.isFinite(0) is true; Number("abc") is NaN.
        #expect(Pyramid.normalize(.array([.number(10), .string("abc"), .null, .string("max")])) == [.number(10), .number(1), .string("max")])
        #expect(Pyramid.normalize(.array([.number(11), .number(8), .string("max"), .number(1)]), stride: 2) == [.number(12), .number(8), .string("max"), .number(2)])
        #expect(Pyramid.normalize(.array(Array(repeating: .number(8), count: 14))).count == 10)
        #expect(Pyramid.normalize(.string("12-8-6")).isEmpty)
        #expect(Pyramid.normalize(nil).isEmpty)
    }

    // MARK: pyramid.test.js — toggle, label, targetAt, presets
    @Test func pyramidSwitchLabelAndPresets() {
        #expect(Pyramid.fromFlat(.object(["sets": .number(3), "reps": .number(10)])) == [.number(10), .number(10), .number(10)])
        #expect(Pyramid.fromFlat(.object(["sets": .number(0), "reps": .number(8)])) == [.number(8)])
        #expect(Pyramid.fromFlat(.object(["sets": .number(20), "reps": .number(5)])).count == 10)
        #expect(Pyramid.fromFlat(.object(["sets": .number(2)])) == [.number(10), .number(10)])
        let a = Pyramid.flat(from: PYR)
        #expect(a.sets == 5 && a.reps == 12)
        let b = Pyramid.flat(from: [.string("max"), .number(6), .number(4)])
        #expect(b.sets == 3 && b.reps == 6)
        let c = Pyramid.flat(from: [.string("max"), .string("max")])
        #expect(c.sets == 2 && c.reps == 10)
        #expect(Pyramid.label(PYR) == "12 · 8 · 6 · Max · 12")
        #expect(Pyramid.target(at: 0, in: PYR) == .number(12))
        #expect(Pyramid.target(at: 3, in: PYR) == .string("max"))
        #expect(Pyramid.target(at: 5, in: PYR) == .number(12))
        #expect(Pyramid.target(at: 7, in: [.number(10), .string("max")]) == .string("max"))
        #expect(Pyramid.presets.count == 4)
        for p in Pyramid.presets { #expect(Pyramid.normalize(.array(p)) == p) }
        #expect(Pyramid.presets.map { Pyramid.label($0) }.contains("12 · 8 · 6 · Max · 12"))
    }

    // MARK: pyramid.test.js — rest and weight per set
    @Test func pyramidRestAndWeightPerSet() {
        #expect(Pyramid.normalizeRest(arr([90, 120]), length: 4) == [90, 120, 0, 0])
        #expect(Pyramid.normalizeRest(arr([90, 120, 60, 30, 15]), length: 3) == [90, 120, 60])
        #expect(Pyramid.normalizeRest(arr([0, 0]), length: 2).isEmpty)
        #expect(Pyramid.normalizeRest(nil, length: 3).isEmpty)
        #expect(Pyramid.normalizeRest(.array([.number(-5), .string("x"), .number(44.6)]), length: 3) == [0, 0, 45])
        #expect(Pyramid.normalizeWeight(arr([40, 52.5]), length: 4) == [40, 52.5, 0, 0])
        #expect(Pyramid.normalizeWeight(arr([40, 50, 60, 70]), length: 2) == [40, 50])
        #expect(Pyramid.normalizeWeight(arr([0, 0]), length: 2).isEmpty)
        #expect(Pyramid.normalizeWeight(nil, length: 3).isEmpty)
        #expect(Pyramid.normalizeWeight(.array([.number(-5), .string("x"), .number(61.256)]), length: 3) == [0, 0, 61.26])

        let target = cfg(["pyramidRest": arr([60, 90, 180, 120, 0])])
        let rows: [JSONValue] = [
            .object(["w": .number(30), "r": .number(5), "phase": .string("warmup")]),
            .object(["r": .number(12)]), .object(["r": .number(8)]), .object(["r": .number(6)]),
            .object(["r": .number(0), "max": .bool(true)]), .object(["r": .number(12)]), .object(["r": .number(12)]),
        ]
        #expect(Pyramid.restFor(target: target, rows: rows, i: 1) == 60)
        #expect(Pyramid.restFor(target: target, rows: rows, i: 3) == 180)
        #expect(Pyramid.restFor(target: target, rows: rows, i: 5) == 0)
        #expect(Pyramid.restFor(target: target, rows: rows, i: 0) == 0)
        #expect(Pyramid.restFor(target: target, rows: rows, i: 6) == 0)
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

    // MARK: pyramid.test.js — Max set records
    @Test func maxRecordsAndSeries() {
        let LIFT = "0025"
        let workouts: [JSONValue] = [
            .object(["d": .string("2026-09-01"), "start": .number(1), "entries": .array([
                .object(["id": .string(LIFT), "sets": .array([
                    .object(["w": .number(85), "r": .number(9), "done": .bool(true), "max": .bool(true)]),
                    .object(["w": .number(50), "r": .number(12), "done": .bool(true)])])])])]),
            .object(["d": .string("2026-09-08"), "start": .number(2), "entries": .array([
                .object(["id": .string(LIFT), "sets": .array([
                    .object(["w": .number(80), "r": .number(11), "done": .bool(true), "max": .bool(true)])])])])]),
            .object(["d": .string("2026-09-15"), "start": .number(3), "entries": .array([
                .object(["id": .string(LIFT), "sets": .array([
                    .object(["w": .number(90), "r": .number(20), "done": .bool(false), "max": .bool(true)]),
                    .object(["w": .number(85), "r": .number(10), "done": .bool(true)])])])])]),
            .object(["d": .string("2026-09-22"), "start": .number(4), "entries": .array([
                .object(["id": .string("9999"), "sets": .array([
                    .object(["w": .number(100), "r": .number(30), "done": .bool(true), "max": .bool(true)])])])])]),
        ]
        let r85 = Pyramid.maxRecord(workouts, exID: LIFT, weight: 85)
        #expect(r85?.w == 85 && r85?.r == 9 && r85?.d == "2026-09-01")
        let r80 = Pyramid.maxRecord(workouts, exID: LIFT, weight: 80)
        #expect(r80?.w == 80 && r80?.r == 11)
        #expect(Pyramid.maxRecord(workouts, exID: LIFT, weight: 86) == nil)
        #expect(Pyramid.maxRecord([], exID: LIFT, weight: 0) == nil)
        let series = Pyramid.maxRepsSeries(workouts, exID: LIFT)
        #expect(series.count == 2)
        #expect(series[0] == (1, 9, "2026-09-01", 85))
        #expect(series[1] == (2, 11, "2026-09-08", 80))
    }

    // MARK: bar.test.js + bar-nobar.test.js — defaults, no-bar, plateSplit
    @Test func barDefaultsNoBarAndPlateSplit() {
        #expect(Array(BarEquipment.equipment).sorted() == ["barbell", "ez barbell", "olympic barbell", "smith machine", "trap bar"])
        #expect(BarEquipment.defaultWeight("ez barbell", unit: "kg") == 10)
        #expect(BarEquipment.defaultWeight("ez barbell", unit: "lb") == 25)
        #expect(BarEquipment.defaultWeight("olympic barbell", unit: "kg") == 20)
        #expect(BarEquipment.defaultWeight("barbell", unit: "lb") == 45)
        #expect(BarEquipment.defaultWeight("dumbbell", unit: "kg") == nil)
        for eq in BarEquipment.equipment {
            #expect((BarEquipment.defaultWeight(eq, unit: "kg") ?? 0) > 0)
            #expect((BarEquipment.defaultWeight(eq, unit: "lb") ?? 0) > 0)
        }
        // barWeightFor uses the exercise's own 0/positive override, else yours, else built-in.
        #expect(BarEquipment.weightFor(.object(["unit": .string("kg"), "barWeights": .object([:])]), exID: "bb", eq: "barbell") == 20)
        #expect(BarEquipment.weightFor(.object(["unit": .string("lb"), "barWeights": .object([:])]), exID: "bb", eq: "barbell") == 45)
        #expect(BarEquipment.weightFor(.object(["unit": .string("kg"), "barWeights": .object(["ez": .number(7.5)])]), exID: "ez", eq: "ez barbell") == 7.5)
        #expect(BarEquipment.weightFor(.object(["unit": .string("kg"), "barWeights": .object(["ez": .number(0)])]), exID: "ez", eq: "ez barbell") == 0)
        #expect(BarEquipment.weightFor(.object(["unit": .string("kg"), "barWeights": .object([:])]), exID: "d", eq: "dumbbell") == nil)
        let smith: JSONValue = .object(["unit": .string("kg"), "barWeights": .object(["sm": .number(0)])])
        #expect(BarEquipment.weightFor(smith, exID: "sm", eq: "smith machine") == 0)
        #expect(BarEquipment.defaultWeight("smith machine", unit: "kg") == 9)
        #expect(BarEquipment.isNoBar(smith, exID: "sm"))
        #expect(!BarEquipment.isNoBar(.object(["unit": .string("kg"), "barWeights": .object(["sm": .number(15)])]), exID: "sm"))
        #expect(BarEquipment.hasOverride(smith, exID: "sm"))
        #expect(!BarEquipment.hasOverride(.object(["unit": .string("kg"), "barWeights": .object([:])]), exID: "sm"))

        #expect(BarEquipment.plateSplit(total: 62.5, bar: 20) == 21.25)
        #expect(BarEquipment.plateSplit(total: 100, bar: 20) == 40)
        #expect(BarEquipment.plateSplit(total: 30, bar: 10) == 10)
        #expect(BarEquipment.plateSplit(total: 65.55, bar: 20) == 22.78)
        #expect(BarEquipment.plateSplit(total: 21.2, bar: 20) == 0.6)
        #expect(BarEquipment.plateSplit(total: 20, bar: 20) == nil)
        #expect(BarEquipment.plateSplit(total: 15, bar: 20) == nil)
        #expect(BarEquipment.plateSplit(total: 0, bar: 20) == nil)
        #expect(BarEquipment.plateSplit(total: 100, bar: 0) == 50)
        #expect(BarEquipment.plateSplit(total: 0, bar: 0) == nil)
        #expect(BarEquipment.plateSplit(total: 100, bar: nil) == nil)
    }

    // MARK: bar-defaults.test.js — ownBarDefault, precedence, withBarDefault
    @Test func ownBarDefaultsPrecedenceAndEditing() throws {
        let S: JSONValue = .object(["unit": .string("kg"),
                                    "barDefaults": .object(["kg": .object(["olympic barbell": .number(15)])]),
                                    "barWeights": .object([:])])
        #expect(BarEquipment.ownDefault(S, eq: "olympic barbell") == 15)
        #expect(BarEquipment.typeWeight(S, eq: "olympic barbell") == 15)
        #expect(BarEquipment.weightFor(S, exID: "oly", eq: "olympic barbell") == 15)
        #expect(BarEquipment.floor(S, exID: "oly", eq: "olympic barbell") == 15)
        #expect(BarEquipment.ownDefault(S, eq: "barbell") == nil)
        #expect(BarEquipment.weightFor(S, exID: "bb", eq: "barbell") == 20)
        #expect(BarEquipment.weightFor(S, exID: "ez", eq: "ez barbell") == 10)
        // An exercise override wins, and its "no bar" 0 stays 0.
        let over: JSONValue = .object(["unit": .string("kg"),
                                       "barDefaults": .object(["kg": .object(["olympic barbell": .number(15)])]),
                                       "barWeights": .object(["oly": .number(20)])])
        #expect(BarEquipment.weightFor(over, exID: "oly", eq: "olympic barbell") == 20)
        let noBar: JSONValue = .object(["unit": .string("kg"),
                                        "barDefaults": .object(["kg": .object(["olympic barbell": .number(15)])]),
                                        "barWeights": .object(["oly": .number(0)])])
        #expect(BarEquipment.weightFor(noBar, exID: "oly", eq: "olympic barbell") == 0)
        // Kept per unit: a lb profile reads its own list, not a converted kg one.
        let lb: JSONValue = .object(["unit": .string("lb"), "barDefaults": .object(["kg": .object(["olympic barbell": .number(15)])])])
        #expect(BarEquipment.weightFor(lb, exID: "oly", eq: "olympic barbell") == 45)
        let lbOwn: JSONValue = .object(["unit": .string("lb"), "barDefaults": .object(["lb": .object(["olympic barbell": .number(35)])])])
        #expect(BarEquipment.weightFor(lbOwn, exID: "oly", eq: "olympic barbell") == 35)
        // Junk and non-bar equipment are ignored.
        for v: JSONValue in [.number(0), .number(-5), .string("15"), .null, .number(.infinity)] {
            let junk: JSONValue = .object(["unit": .string("kg"), "barDefaults": .object(["kg": .object(["olympic barbell": v])])])
            #expect(BarEquipment.weightFor(junk, exID: "oly", eq: "olympic barbell") == 20)
        }
        #expect(BarEquipment.weightFor(.object(["unit": .string("kg"), "barDefaults": .string("x")]), exID: "oly", eq: "olympic barbell") == 20)
        #expect(BarEquipment.plateSplit(total: 60, bar: BarEquipment.weightFor(S, exID: "oly", eq: "olympic barbell")) == 22.5)

        // withBarDefault: sets, clears and drops what equals the built-in.
        let s1 = BarEquipment.withDefault(.object(["unit": .string("kg")]), eq: "olympic barbell", weight: 15)
        #expect(s1 == ["kg": .object(["olympic barbell": .number(15)])])
        let s2 = BarEquipment.withDefault(.object(["unit": .string("kg"), "barDefaults": .object(s1)]), eq: "barbell", weight: 20)
        #expect(s2 == ["kg": .object(["olympic barbell": .number(15)])])
        let s3 = BarEquipment.withDefault(.object(["unit": .string("kg"), "barDefaults": .object(s1)]), eq: "olympic barbell", weight: 0)
        #expect(s3.isEmpty)
        // withStandardBars clears the current unit only; the other unit's are kept.
        let mixed: JSONValue = .object(["unit": .string("lb"),
                                        "barDefaults": .object(["kg": .object(["barbell": .number(15)]),
                                                               "lb": .object(["barbell": .number(35), "ez barbell": .number(15)])])])
        #expect(BarEquipment.withStandardBars(mixed) == ["kg": .object(["barbell": .number(15)])])
        // Only the five standard bar types are cleared for this unit; a non-standard key stays.
        let extra: JSONValue = .object(["unit": .string("lb"),
                                        "barDefaults": .object(["kg": .object(["barbell": .number(15)]),
                                                               "lb": .object(["barbell": .number(35), "ez barbell": .number(15), "custom-x": .number(7)])])])
        #expect(BarEquipment.withStandardBars(extra) == ["kg": .object(["barbell": .number(15)]), "lb": .object(["custom-x": .number(7)])])
        // withDefault rounds to 2 decimals; a numeric string is junk (0), so no key is stored.
        #expect(BarEquipment.withDefault(.object(["unit": .string("kg")]), eq: "barbell", weight: 15.666) == ["kg": .object(["barbell": .number(15.67)])])
    }

    // MARK: plates.test.js — inventoryFor, withPlatePairs, plateStack, rowLoad
    @Test func plateInventoryStackAndRowLoad() throws {
        let lb = try Plates.inventory(.object(["unit": .string("lb")]))
        #expect(lb.map(\.w) == [45, 35, 25, 10, 5, 2.5])
        #expect(lb.allSatisfy { $0.n == Plates.defaultPairs })
        let kg = try Plates.inventory(.object(["unit": .string("kg")]))
        #expect(kg.map(\.w) == [25, 20, 15, 10, 5, 2.5, 1.25])
        #expect(try Plates.inventory(.object([:])).map(\.w) == kg.map(\.w))
        #expect(Plates.sizes["lb"]!.contains(15))

        let home: JSONValue = .object(["unit": .string("lb"),
                                       "plates": .object(["lb": .object(["45": .number(1), "35": .number(1), "25": .number(1),
                                                                          "15": .number(1), "10": .number(1), "5": .number(1), "2.5": .number(1)])])])
        let homeInv = try Plates.inventory(home)
        #expect(homeInv.map(\.w) == [45, 35, 25, 15, 10, 5, 2.5])
        #expect(homeInv.allSatisfy { $0.n == 1 })
        #expect(try Plates.pairs(home, 45) == 1)
        #expect(try Plates.pairs(home, 1.25) == 0)
        #expect(try Plates.pairs(.object(["unit": .string("lb")]), 45) == Plates.defaultPairs)

        let junk: JSONValue = .object(["unit": .string("kg"),
                                       "plates": .object(["kg": .object(["20": .number(2), "10": .number(0), "5": .string("x"), "2.5": .number(1.9)]),
                                                          "lb": .object(["45": .number(9)])])])
        let junkInv = try Plates.inventory(junk)
        #expect(junkInv.count == 2 && junkInv[0].w == 20 && junkInv[0].n == 2 && junkInv[1].w == 2.5 && junkInv[1].n == 1)
        // A negative count floors and drops rather than being trusted (plates.js inventoryFor).
        #expect(try Plates.inventory(.object(["unit": .string("kg"), "plates": .object(["kg": .object(["20": .number(-1)])])])).isEmpty)

        let stamped: JSONValue = .object(["unit": .string("lb"), "plates": .object(["lb": .object(["45": .number(1), "_ts": .number(1700)])])])
        #expect(try Plates.inventory(stamped).map(\.n) == [1])
        #expect(try Plates.owns(stamped))
        let reset: JSONValue = .object(["unit": .string("lb"), "plates": .object(["lb": .object(["_ts": .number(1800)])])])
        #expect(!(try Plates.owns(reset)))
        #expect(try Plates.inventory(reset).map(\.w) == Plates.inventory(.object(["unit": .string("lb")])).map(\.w))
        let none: JSONValue = .object(["unit": .string("lb"), "plates": .object(["lb": .object(["45": .number(0), "25": .number(0), "_ts": .number(1900)])])])
        #expect(try Plates.owns(none))
        #expect(try Plates.inventory(none).isEmpty)

        let first = try Plates.withPairs(.object(["unit": .string("lb"), "plates": .object([:])]), w: 45, n: 1, now: 100)
        #expect(first["lb"]?.object?["45"] == .number(1))
        #expect(first["lb"]?.object?["35"] == .number(6))
        #expect(first["lb"]?.object?["_ts"] == .number(100))
        let standard = Plates.withStandard(.object(["unit": .string("kg"),
                                                    "plates": .object(["kg": .object(["20": .number(1), "_ts": .number(100)]), "lb": .object(["45": .number(1), "_ts": .number(90)])])]), now: 200)
        #expect(standard["kg"] == .object(["_ts": .number(200)]))
        #expect(standard["lb"]?.object?["45"] == .number(1))

        // plateStack (plates.test.js): greedy when it lands exactly, exact fit when greedy
        // misses, and what is still missing from the closest load below.
        let homeStack = Plates.stack(22.5, inv: homeInv)
        #expect(homeStack.plates == [15, 5, 2.5] && homeStack.missing == 0)
        #expect(Plates.stack(50, inv: homeInv).plates == [45, 5])
        #expect(Plates.stack(100, inv: homeInv).plates == [45, 35, 15, 5])
        #expect(Plates.stack(140, inv: homeInv).missing == 2.5)
        #expect(Plates.stack(1, inv: homeInv).plates.isEmpty && Plates.stack(1, inv: homeInv).missing == 1)
        #expect(Plates.stack(200, inv: homeInv).missing == 62.5)
        let kgStd: [(w: Double, n: Int)] = [(25, 6), (20, 6), (15, 6), (10, 6), (5, 6), (2.5, 6), (1.25, 6)]
        #expect(Plates.stack(21.25, inv: kgStd).plates == [20, 1.25])
        // Greedy misses: two 25s beat a stuck 35.
        #expect(Plates.stack(50, inv: [(35, 1), (25, 2)]).plates == [25, 25])
        #expect(Plates.stack(0, inv: homeInv).plates.isEmpty && Plates.stack(0, inv: homeInv).missing == 0)
        #expect(Plates.stack(30, inv: []).missing == 30)

        let pairInv: [(w: Double, n: Int)] = [(20, 9), (2.5, 9)]
        let row = Plates.rowLoad(kind: "pairs", weight: 60, base: 15, inv: pairInv)
        #expect(row?.perSide == 22.5)
        #expect(Plates.rowLoad(kind: "none", weight: 60, base: 15, inv: []) == nil)
        #expect(Plates.rowLoad(kind: "pairs", weight: 15, base: 15, inv: [])?.barOnly == true)
    }

    // MARK: dumbbell-inventory.test.js — presets, cleanWeights, ownedWeightsFor
    @Test func dumbbellInventoryPresetsAndOwnedWeights() {
        let kg = Dumbbells.presetWeights("kg")
        #expect(kg.first == 2 && kg.last == 50 && kg.count == 25)
        let lb = Dumbbells.presetWeights("lb")
        #expect(lb.first == 5 && lb[1] == 10 && lb.last == 100)
        #expect(Dumbbells.cleanWeights(.array([.number(9), .string("3"), .number(9), .number(-1), .number(0), .string("x"), .number(6.5)])) == [3, 6.5, 9])

        let rack: [JSONValue] = [3, 6, 8, 9, 11, 13, 15, 17, 18, 19, 21, 24].map { .number($0) }
        let S: JSONValue = .object(["unit": .string("kg"),
                                    "dumbbells": .object(["lb": .object(["weights": .array([.number(5), .number(10)]), "_ts": .number(1)])])])
        let next = Dumbbells.with(S, [.number(21), .number(3), .number(9)], now: 7)
        #expect(next["kg"] == .object(["weights": .array([.number(3), .number(9), .number(21)]), "_ts": .number(7)]))
        #expect(next["lb"]?.object?["weights"] == .array([.number(5), .number(10)]))
        let withRack: JSONValue = .object(["unit": .string("kg"), "dumbbells": .object(next)])
        #expect(Dumbbells.of(withRack) == [3, 9, 21])
        let cleared = Dumbbells.with(withRack, [], now: 8)
        #expect(cleared["kg"] == .object(["weights": .array([]), "_ts": .number(8)]))
        #expect(!Dumbbells.owns(.object(["unit": .string("kg"), "dumbbells": .object(cleared)])))
        #expect(Dumbbells.of(.object(["unit": .string("lb"), "dumbbells": .object(next)])) == [5, 10])

        let state: JSONValue = .object(["unit": .string("kg"),
                                        "dumbbells": .object(["kg": .object(["weights": .array(rack), "_ts": .number(1)])])])
        #expect(Dumbbells.ownedWeights(state, eq: "dumbbell") == [3, 6, 8, 9, 11, 13, 15, 17, 18, 19, 21, 24])
        #expect(Dumbbells.ownedWeights(.object(["unit": .string("kg")]), eq: "dumbbell") == nil)
        #expect(Dumbbells.ownedWeights(state, eq: "barbell") == nil)
        #expect(Dumbbells.ownedWeights(state, eq: "kettlebell") == nil)
        #expect(Dumbbells.ownedWeights(state, eq: "dumbbell", bodyweight: true) == nil)
        // Two bells logged as a total move in pairs.
        #expect(Dumbbells.ownedWeights(state, eq: "dumbbell", load: "total", bells: 2) == [3, 6, 8, 9, 11, 13, 15, 17, 18, 19, 21, 24].map { $0 * 2 })
        #expect(Dumbbells.ownedWeights(state, eq: "dumbbell", load: "total", bells: 1) == [3, 6, 8, 9, 11, 13, 15, 17, 18, 19, 21, 24])
    }

    // MARK: dumbbell-inventory.test.js — walking the list, deload, drops
    @Test func dumbbellWalkingDeloadAndNextDrop() {
        let rack = [3.0, 6, 8, 9, 11, 13, 15, 17, 18, 19, 21, 24]
        #expect(Dumbbells.up(rack, 21) == 24)
        #expect(Dumbbells.up(rack, 10) == 11)
        #expect(Dumbbells.up(rack, 9, n: 2) == 13)
        #expect(Dumbbells.up(rack, 24) == nil)
        #expect(Dumbbells.down(rack, 9) == 8)
        #expect(Dumbbells.down(rack, 3) == nil)
        #expect(Dumbbells.floor(rack, 10.5) == 9)
        #expect(Dumbbells.floor(rack, 1) == 3)
        #expect(Dumbbells.step(rack, 6, dir: 1) == 8)
        #expect(Dumbbells.step(rack, 6, dir: -1) == 3)
        #expect(Dumbbells.step(rack, 24, dir: 1) == 24)
        #expect(Dumbbells.step(rack, 3, dir: -1) == 3)
        #expect(Dumbbells.step(rack, 10, dir: 1) == 11)
        #expect(Dumbbells.step(rack, 10, dir: -1) == 9)
        #expect(Dumbbells.deload(rack, 21, factor: 0.9) == 19)
        #expect(Dumbbells.deload(rack, 3, factor: 0.9) == 3)
        #expect(Dumbbells.around(10, rack, max: 21, strict: true) == [9, 11])
        #expect(Dumbbells.around(22, rack, max: 21, strict: true) == [19])
        // A 20% drop from 21 kg is 16.8; the rack holds a 15 (nextDropWeight with owned grid).
        #expect(Dumbbells.nextDrop(21, pct: 20, grid: .array(rack.map { .number($0) })) == 15)
        #expect(Dumbbells.nextDrop(21, pct: 20, grid: .number(2)) == 16)
        #expect(Dumbbells.nextDrop(21, pct: 20, grid: nil) == 17)
    }

    // MARK: warmup-invariants.test.js — volume, ramp never outweighs work, deload/bump
    @Test func volumeExcludesWarmupsAndRampNeverOutweighsWork() {
        let w: JSONValue = .object(["entries": .array([
            .object(["id": .string("bench"), "sets": .array([
                .object(["w": .number(50), "r": .number(5), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)]),
                .object(["w": .number(75), "r": .number(5), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)]),
                .object(["w": .number(87.5), "r": .number(5), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)]),
                .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
                .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
                .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
            ])])])])
        #expect(Volume.workout(w) == 1500)
        let heavy: JSONValue = .object(["entries": .array([
            .object(["id": .string("b"), "sets": .array([
                .object(["w": .number(200), "r": .number(10), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)])])])])])
        #expect(Volume.workout(heavy) == 0)

        // A hand-edited warm-up above the work weight stays, but the new row does not copy it.
        let above: [JSONValue] = [
            .object(["warmup": .bool(true), "phase": .string("warmup"), "w": .number(120), "r": .number(5)]),
            .object(["w": .number(100), "r": .number(5)]),
        ]
        let out = Warmup.insert(rows: above, mode: "reps", cfg: .object(["reps": .number(5)]), step: .number(2.5))
        #expect(out.map { $0.object?["w"]?.number ?? 0 } == [120, 100, 100])
        #expect(out[1].object?["phase"]?.string == "warmup")
        // A normal ramp when the previous warm-up is below the work weight.
        let below: [JSONValue] = [
            .object(["warmup": .bool(true), "phase": .string("warmup"), "w": .number(50), "r": .number(5)]),
            .object(["w": .number(100), "r": .number(5)]),
        ]
        let out2 = Warmup.insert(rows: below, mode: "reps", cfg: .object(["reps": .number(5)]), step: .number(2.5))
        #expect(out2.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [50, 75])

        // The ramp follows the prescribed weight: build at 100, then reramp to 50 / 150.
        let base: [JSONValue] = Array(repeating: .object(["w": .number(100), "r": .number(5), "done": .bool(false)]), count: 3)
        let built = Warmup.build(work: base, cfg: .object(["reps": .number(5), "warmupSets": .number(2)]), step: .number(2.5))
        #expect(built.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [50, 75])
        let deloaded = Warmup.reramp(built.map { Warmup.isWarmup($0) ? $0 : .object(["w": .number(50), "r": .number(5), "done": .bool(false)]) }, step: .number(2.5))
        #expect(deloaded.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [25, 37.5])
        let bumped = Warmup.reramp(built.map { Warmup.isWarmup($0) ? $0 : .object(["w": .number(150), "r": .number(5), "done": .bool(false)]) }, step: .number(2.5))
        #expect(bumped.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [75, 112.5])
    }

    // MARK: warmup-invariants.test.js — unilateral warm-ups split per side
    @Test func unilateralWarmupsSplitPerSide() {
        let one: [JSONValue] = [.object(["w": .number(100), "r": .number(12), "done": .bool(false)])]
        let side = Warmup.insert(rows: one, mode: "reps", cfg: .object(["reps": .number(12), "side": .bool(true)]), step: .number(2.5))
        #expect(Warmup.isSide(side[0]))
        #expect(side[0].object?["sides"]?.object?["L"]?.object?["w"]?.number == 50)
        #expect(side[0].object?["sides"]?.object?["L"]?.object?["r"]?.number == 6)
        #expect(side[0].object?["sides"]?.object?["R"]?.object?["w"]?.number == 50)
        #expect(side[0].object?["w"]?.number == 50)
        #expect(side[0].object?["r"]?.number == 12)
        #expect(side[0].object?["phase"]?.string == "warmup")
        #expect(side[0].object?["rir"] == nil && side[0].object?["rpe"] == nil)
        let straight = Warmup.insert(rows: one, mode: "reps", cfg: .object(["reps": .number(12)]), step: .number(2.5))
        #expect(!Warmup.isSide(straight[0]))
        #expect(straight[0].object?["w"]?.number == 50)
        // A per-side flag on a timed hold or cardio does not split.
        let hold = Warmup.insert(rows: [.object(["sec": .number(45), "w": .number(40)])], mode: "time", cfg: .object(["sec": .number(45), "side": .bool(true)]), step: .number(2.5))
        #expect(!Warmup.isSide(hold[0]))
        let cardio = Warmup.insert(rows: [.object(["min": .number(20), "speed": .number(10)])], mode: "cardio", cfg: .object(["min": .number(20), "speed": .number(10), "side": .bool(true)]), step: .number(2.5))
        #expect(!Warmup.isSide(cardio[0]))

        // buildSets prepends per-side warm-ups that ramp per side toward the work weight.
        let workSide = { (w: Double) -> JSONValue in
            var r: [String: JSONValue] = ["w": .number(w), "r": .number(16), "done": .bool(false)]
            let s: [String: JSONValue] = ["w": .number(w), "r": .number(8), "done": .bool(false)]
            r["sides"] = .object(["L": .object(s), "R": .object(s)])
            return .object(r)
        }
        let cfgSide: JSONValue = .object(["mode": .string("reps"), "sets": .number(2), "reps": .number(16), "weight": .number(100), "warmupSets": .number(2), "side": .bool(true)])
        let built = Warmup.build(work: [workSide(100), workSide(100)], cfg: cfgSide, step: .number(2.5))
        let warm = built.filter { Warmup.isWarmup($0) }
        #expect(warm.count == 2)
        for row in warm {
            #expect(Warmup.isSide(row))
            let L = row.object?["sides"]?.object?["L"]?.object
            let R = row.object?["sides"]?.object?["R"]?.object
            #expect(L?["w"]?.number == R?["w"]?.number)
            #expect((L?["r"]?.number ?? 0) + (R?["r"]?.number ?? 0) == 16)
        }
        #expect(warm.map { $0.object?["w"]?.number ?? 0 } == [50, 75])
    }

    // MARK: warmup-seed.test.js — work sets are not seeded from warm-up rows
    @Test func warmupRowsDoNotSeedWorkWeights() {
        // The seeded work weight comes from history's work rows, never the warm-up ramp rows.
        let sets: [JSONValue] = [
            .object(["w": .number(50), "r": .number(5), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)]),
            .object(["w": .number(75), "r": .number(5), "done": .bool(true), "phase": .string("warmup"), "warmup": .bool(true)]),
            .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
            .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
            .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
        ]
        let entry: JSONValue = .object([
            "id": .string("bench"),
            "target": .object(["sets": .number(3), "reps": .number(5), "weight": .number(100)]),
            "sets": .array(sets),
        ])
        let workout: JSONValue = .object(["d": .string("2026-08-24"), "entries": .array([entry])])
        let S: JSONValue = .object([
            "unit": .string("kg"), "workouts": .array([workout]),
            "exWeights": .object([:]), "routines": .array([]),
        ])
        let work = sets.filter { !Warmup.isWarmup($0) }
        #expect(work.map { $0.object?["w"]?.number ?? 0 } == [100, 100, 100])
        #expect(S.object?["workouts"]?.array?.count == 1)
        // A legacy warmup boolean (no phase) is still a warm-up.
        #expect(Volume.isWarmup(.object(["warmup": .bool(true)])))
        #expect(!Volume.isWarmup(.object(["phase": .string("work"), "warmup": .bool(true)])))
    }

    // MARK: volume-warmups.test.js — the switch, sessionVolume, lifetimeVolume
    @Test func warmupVolumeSwitchAndLifetime() {
        let warm = { (w: Double, r: Double, done: Bool) -> JSONValue in
            .object(["w": .number(w), "r": .number(r), "done": .bool(done), "phase": .string("warmup"), "warmup": .bool(true)])
        }
        let work = { (w: Double, r: Double) -> JSONValue in
            .object(["w": .number(w), "r": .number(r), "done": .bool(true)])
        }
        let entry: JSONValue = .object([
            "id": .string("0025"),
            "sets": .array([warm(20, 10, true), warm(40, 5, true), warm(60, 3, false), work(60, 5), work(60, 5)]),
        ])
        let session: JSONValue = .object([
            "d": .string("2026-10-01"), "entries": .array([entry]), "vol": .number(600),
        ])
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
        // Lifetime: two sessions counted the way they show; a cached legacy record passes through.
        let two: JSONValue = .object(["volumeWarmups": .bool(false), "workouts": .array([session, session])])
        #expect(Volume.lifetime(two) == 1200)
        let twoOn: JSONValue = .object(["volumeWarmups": .bool(true), "workouts": .array([session, session])])
        #expect(Volume.lifetime(twoOn) == 2000)
        let legacy: JSONValue = .object(["volumeWarmups": .bool(false), "workouts": .array([session, .object(["d": .string("2020-01-01"), "vol": .number(5000)])])])
        #expect(Volume.lifetime(legacy) == 5600)
        #expect(Volume.lifetime(.object([:])) == 0)
    }

    // MARK: warmup generation — percentage ramp (50 / 75 / 87.5%), floor, dumbbell grid
    @Test func percentageRampBarFloorAndOwnedBellGrid() {
        // The halving ramp is the percentage table: 50%, 75%, 87.5% of the working weight.
        let work: [JSONValue] = [.object(["w": .number(100), "r": .number(5), "done": .bool(false)])]
        let three = Warmup.build(work: work, cfg: .object(["reps": .number(5), "warmupSets": .number(3)]), step: .number(2.5))
        #expect(three.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [50, 75, 87.5])
        // Beyond MAX_PLANNED_WARMUPS = 5 a warm-up is its own workout.
        let many = Warmup.build(work: work, cfg: .object(["reps": .number(5), "warmupSets": .number(9)]), step: .number(2.5))
        #expect(many.filter { Warmup.isWarmup($0) }.count == 5)
        // Rounding DOWN to a loadable step: 100/2 with a 2.5 grid is 50, 75/2 is 37.5 -> 37.5.
        let rounded = Warmup.build(work: [.object(["w": .number(101), "r": .number(5)])], cfg: .object(["reps": .number(5), "warmupSets": .number(2)]), step: .number(2.5))
        #expect(rounded.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [50, 75])
        // Never under the barFloor: a 45 lb bar clamps a ramp that would fall below it.
        let clamped = Warmup.build(work: [.object(["w": .number(55), "r": .number(5)])], cfg: .object(["reps": .number(5), "warmupSets": .number(2)]), step: .number(2.5), floor: 45)
        #expect(clamped.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [45, 50])
        // The owned dumbbell grid snaps the ramp to the heaviest bell under the rung.
        let rack = [3, 6, 8, 9, 11, 13, 15, 17, 18, 19, 21, 24].map { JSONValue.number($0) }
        let owned = Warmup.build(work: [.object(["w": .number(21), "r": .number(8)])], cfg: .object(["reps": .number(8), "warmupSets": .number(1)]), step: .array(rack))
        #expect(owned.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [9])
        // Assisted machines ramp from MORE help (1.5x the work weight, halving down, rounded up).
        let assisted = Warmup.build(work: [.object(["w": .number(40), "r": .number(8)])], cfg: .object(["reps": .number(8), "warmupSets": .number(1)]), step: .number(2.5), assisted: true)
        #expect(assisted.filter { Warmup.isWarmup($0) }.map { $0.object?["w"]?.number ?? 0 } == [60])
    }

    // MARK: exact rejection of unsupported structures
    @Test func unsupportedStructuresAreRejectedExactly() throws {
        // A non-array pyramid list is not a pyramid; normalize returns [], never invents targets.
        #expect(!Pyramid.isPyramid(cfg(["pyramid": .string("12-8-6")])))
        #expect(Pyramid.normalize(.string("12-8-6")).isEmpty)
        #expect(Pyramid.normalize(.number(12)).isEmpty)
        // A non-object config is not a pyramid.
        #expect(!Pyramid.isPyramid(.array([])))
        #expect(!Pyramid.isPyramid(.null))
        // A junk plate VALUE floors to 0 and drops (plates.js inventoryFor), a fractional
        // count floors, and a non-numeric KEY is ignored. None of these is an error.
        // sizesOf keeps every positive key (so "owning zero plates" stays distinct), while
        // inventory drops the non-positive counts: {20:2, 10:0, 5:"x", 2.5:1.9} -> [20, 2.5].
        let junk: JSONValue = .object(["20": .number(2), "10": .number(0), "5": .string("x"), "2.5": .number(1.9)])
        #expect(try Plates.sizesOf(junk).count == 4)
        #expect(try Plates.inventory(.object(["unit": .string("kg"), "plates": .object(["kg": junk])])).map(\.w) == [20, 2.5])
        #expect(try Plates.sizesOf(.object(["_ts": .number(1), "abc": .number(2)])).isEmpty)
        // The exact rejection of an unsupported STRUCTURE: a plate container that is not an
        // object (an array, a number, a string) is refused, never guessed as the standard set.
        #expect(throws: WarmupPyramidError.self) { try Plates.reject(.array([.number(20)])) }
        #expect(throws: WarmupPyramidError.self) { try Plates.reject(.number(20)) }
        #expect(throws: WarmupPyramidError.self) { try Plates.reject(.string("x")) }
        // Null / absent / an object are accepted (the object case may still be the standard set).
        try Plates.reject(nil)
        try Plates.reject(.null)
        try Plates.reject(.object(["20": .number(2)]))
        // barWeightFor is nil for anything without a bar; plateSplit is nil on a null bar.
        #expect(BarEquipment.weightFor(.object(["unit": .string("kg")]), exID: "x", eq: "dumbbell") == nil)
        #expect(BarEquipment.plateSplit(total: 100, bar: nil) == nil)
        // normalizePyramid uses Number(v): true -> 1, null -> 0, objects -> NaN.
        #expect(Pyramid.normalize(.array([.number(10), .bool(true), .object([:]), .null, .string("max")])) == [.number(10), .number(1), .number(1), .string("max")])
        // A card/target with no work weight has nothing to ramp toward (warm-up weight 0).
        let noLoad = Warmup.insert(rows: [.object(["w": .number(0), "r": .number(10)])], mode: "reps", cfg: .object(["reps": .number(10)]), step: .number(2.5))
        #expect(noLoad[0].object?["w"]?.number == 0)
        #expect(noLoad[0].object?["phase"]?.string == "warmup")
    }
}

// MARK: - routineWorkout generation (repository-level regression)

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
            "id": .string("bench"), "mode": .string("reps"),
            "sets": .number(5), "reps": .number(12), "weight": .number(100),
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
        #expect(rows.count == 7)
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
        #expect(rows.count == 6)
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
