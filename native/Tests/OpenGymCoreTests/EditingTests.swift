import Foundation
import Testing
@testable import OpenGymCore

struct EditingTests {
    func repository() throws -> WorkoutRepository {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return try WorkoutRepository(fileURL: directory.appendingPathComponent("state.json"))
    }
    @Test func profileEditingPersistsAndProtectsTraining() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.setValue(key: "theme", value: .string("light"))
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "name": .string("Push"), "ex": .array([])])
        try repo.setValue(key: "week", value: .object(["1": .array([.string("r")])]))
        try repo.remove(collection: "routines", id: "r")
        #expect(repo.state.backup.raw["week"]?.object?["1"] == .array([]))
        #expect(throws: GymError.self) { try repo.setValue(key: "active", value: .null) }
        #expect(throws: GymError.self) { try repo.setValue(key: "unit", value: .string("lb")) }
        #expect(try WorkoutRepository(fileURL: repo.fileURL).state == repo.state)
    }
    @Test func advancedLoggingLifecycle() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let now = Date(timeIntervalSince1970: 1800000000)
        try repo.startWorkout(name: "Mixed", exerciseIDs: ["time","cardio","drop"], now: now)
        try repo.addActiveSet(entryIndex: 0, fields: ["mode": .string("time"), "sec": .number(30), "w": .number(0)])
        try repo.addActiveSet(entryIndex: 1, fields: ["mode": .string("cardio"), "min": .number(10), "speed": .number(6)])
        try repo.addActiveSet(entryIndex: 2, fields: ["w": .number(20), "r": .number(8), "type": .string("dropset"), "drops": .array([.object(["w": .number(10), "r": .number(6)])])])
        for index in 0..<3 { try repo.completeActiveSet(entryIndex: index, setIndex: 0, now: now.addingTimeInterval(60)) }
        #expect(SetSemantics.volume(repo.state.backup.active!.entries[2].sets[0].raw) == 220)
        try repo.finishRecordedWorkout(now: now.addingTimeInterval(90))
        #expect(repo.state.backup.workouts.first?.entries.count == 3)
        #expect(try WorkoutRepository(fileURL: repo.fileURL).state == repo.state)
    }
    @Test func finishedWorkoutRemovesOrphanedSuperset() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let json = #"{"workouts":[],"active":{"id":"w","start":1000000,"entries":[{"id":"a","sg":"g","sgName":"Pair","sets":[{"w":20,"r":8,"done":true}]},{"id":"b","sg":"g","sets":[{"w":20,"r":8,"done":false}]}]}}"#
        try repo.importBackup(Data(json.utf8))
        try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 1100))
        let entries = repo.state.backup.workouts[0].entries
        #expect(entries.count == 1)
        #expect(entries[0].raw["sg"] == nil)
        #expect(entries[0].raw["sgName"] == nil)
    }
    @Test func unknownModesAndPartialSidesAreRejected() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let source = #"{"workouts":[],"active":{"id":"a","start":1000,"entries":[{"id":"x","sets":[{"mode":"future","unit":"unknown","w":20,"r":8,"done":false}]}]}}"#
        try repo.importBackup(Data(source.utf8)); let before = repo.state
        #expect(throws: GymError.self) { try repo.completeActiveSet(entryIndex: 0, setIndex: 0) }
        #expect(repo.state == before)
        try repo.cancelWorkout()
        let sides = #"{"workouts":[],"active":{"id":"a","start":1000,"entries":[{"id":"x","sets":[{"w":20,"r":8,"done":false,"sides":{"L":{"w":20,"r":4,"done":true},"R":{"w":20,"r":4,"done":false}}}]}]}}"#
        try repo.importBackup(Data(sides.utf8))
        try repo.finishRecordedWorkout()
        let saved = repo.state.backup.workouts.last!.entries[0].sets[0]
        #expect(saved.raw["sides"]?.object?["L"]?.object?["done"]?.bool == true)
        #expect(saved.raw["sides"]?.object?["R"]?.object?["done"]?.bool == false)
        #expect(repo.state.backup.workouts.last?.completedSetCount == 1)
        let inconsistent = sides.replacingOccurrences(of: "\"done\":false,\"sides\"", with: "\"done\":true,\"sides\"")
        let second = try repository(); defer { try? FileManager.default.removeItem(at: second.fileURL.deletingLastPathComponent()) }
        try second.importBackup(Data(inconsistent.utf8))
        let inconsistentState = second.state
        #expect(throws: GymError.self) { try second.finishRecordedWorkout() }
        #expect(second.state == inconsistentState)
    }
    @Test func completingBothSidesRequiresValidValuesForBoth() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let json = #"{"workouts":[],"active":{"id":"a","start":1000,"entries":[{"id":"x","sets":[{"w":20,"r":8,"done":false,"sides":{"L":{"w":20,"r":4,"done":false},"R":{"w":20,"r":0,"done":false}}}]}]}}"#
        try repo.importBackup(Data(json.utf8))
        let before = repo.state
        #expect(throws: GymError.self) { try repo.completeActiveSet(entryIndex: 0, setIndex: 0) }
        #expect(repo.state == before)
    }
    @Test func sideAndRestPauseVolume() throws {
        let row: [String: JSONValue] = ["sides": .object([
            "L": .object(["w": .number(10), "r": .number(8), "done": .bool(true), "type": .string("restpause"), "clusters": .array([.object(["r": .number(3)])])]),
            "R": .object(["w": .number(12), "r": .number(8), "done": .bool(true)])])]
        #expect(SetSemantics.volume(row) == 176)
    }
    @Test func unitConversionChangesNumbersNotOnlyLabel() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.importBackup(Data(#"{"unit":"kg","bodyweight":[{"d":"2026-10-31","w":78.6}],"measurements":[{"d":"2026-10-31","waist":80}],"plates":{"kg":[20]},"workouts":[],"active":{"id":"a","entries":[{"id":"x","sets":[{"w":20,"r":8,"done":false}]}]}}"#.utf8))
        try repo.changeUnit(to: "lb")
        #expect(repo.state.backup.active?.entries[0].sets[0].weight == 44)
        #expect(repo.state.backup.raw["bodyweight"]?.array?.first?.object?["w"]?.number == 173.3)
        #expect(repo.state.backup.raw["measurements"]?.array?.first?.object?["waist"]?.number == 80)
        try repo.changeUnit(to: "kg")
        #expect(repo.state.backup.raw["bodyweight"]?.array?.first?.object?["w"]?.number == 78.6)
        #expect(repo.state.backup.active?.entries[0].sets[0].weight == 20)
    }
    @Test func historyEditRepeatAndLogKeepIdentity() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let entry: [String: JSONValue] = ["id": .string("x"), "sets": .array([.object(["w": .number(20), "r": .number(8), "done": .bool(true)])])]
        try repo.logWorkout(name: "Past", date: Date(timeIntervalSince1970: 1000), durationMinutes: 30, entries: [entry])
        let id = repo.state.backup.workouts[0].id
        try repo.updateWorkout(id: id, fields: ["name": .string("Edited")])
        #expect(repo.state.backup.workouts.count == 1)
        #expect(repo.state.backup.workouts[0].id == id)
        try repo.repeatWorkout(id: id)
        #expect(repo.state.backup.active?.id != id)
        #expect(repo.state.backup.active?.completedSetCount == 0)
        try repo.deleteWorkout(id: id)
        #expect(repo.state.backup.workouts.isEmpty)
        #expect(repo.state.backup.active != nil)
    }
    @Test func liveQueueBlocksRoutineDeletionAtomically() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "ex": .array([])])
        try repo.setValue(key: "queue", value: .object(["routineIds": .array([.string("r")])]))
        let before = repo.state
        #expect(throws: GymError.self) { try repo.remove(collection: "routines", id: "r") }
        #expect(repo.state == before)
    }
}

extension EditingTests {
    @Test func routineStartsExplicitPlanWithoutProgression() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "name": .string("Push"), "ex": .array([.object(["id": .string("x"), "sets": .number(3), "reps": .number(8), "weight": .number(20)])])])
        try repo.startRoutine(id: "r")
        #expect(repo.state.backup.active?.entries[0].sets.count == 3)
        #expect(repo.state.backup.active?.entries[0].sets[0].weight == 20)
        #expect(repo.state.backup.active?.raw["routineId"]?.string == "r")
    }
    @Test func routineMarksOnlyLastWorkSetForFailure() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "ex": .array([.object(["id": .string("x"), "sets": .number(3), "reps": .number(8), "lastToFailure": .bool(true)])])])
        try repo.startRoutine(id: "r")
        let rows = repo.state.backup.active!.entries[0].sets
        #expect(rows.map { $0.raw["failure"]?.bool == true } == [false, false, true])
        try repo.cancelWorkout()
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "ex": .array([.object(["id": .string("x"), "mode": .string("time"), "side": .bool(true), "sets": .number(2), "sec": .number(30), "lastToFailure": .bool(true)])])])
        try repo.startRoutine(id: "r")
        #expect(repo.state.backup.active!.entries[0].sets.map { $0.raw["failure"]?.bool == true } == [false, false, true, true])
    }
    @Test func oddPerSidePrescriptionRoundsLikeUpstream() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "ex": .array([.object(["id": .string("x"), "sets": .number(1), "reps": .number(5), "weight": .number(10), "side": .bool(true), "restSec": .number(60)])])])
        try repo.startRoutine(id: "r")
        let row = repo.state.backup.active!.entries[0].sets[0].raw
        #expect(row["r"]?.number == 6)
        #expect(row["sides"]?.object?["L"]?.object?["r"]?.number == 3)
        #expect(row["sides"]?.object?["L"]?.object?["restSec"] == nil)
    }
    @Test func timedPerSideRoutineCreatesLeftAndRightRows() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.upsert(collection: "routines", item: ["id": .string("r"), "name": .string("Holds"), "ex": .array([.object(["id": .string("x"), "mode": .string("time"), "side": .bool(true), "sets": .number(2), "sec": .number(30)])])])
        try repo.startRoutine(id: "r")
        let rows = repo.state.backup.active!.entries[0].sets
        #expect(rows.count == 4)
        #expect(rows.compactMap { $0.raw["side"]?.string } == ["L", "R", "L", "R"])
        #expect(rows.allSatisfy { $0.raw["sec"]?.number == 30 && !$0.done })
    }
    @Test func multipleRoutinesStartTogetherOrLeaveStateUntouched() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        for id in ["a", "b"] {
            try repo.upsert(collection: "routines", item: ["id": .string(id), "name": .string(id), "ex": .array([.object(["id": .string(id), "sets": .number(2), "reps": .number(8)])])])
        }
        let before = repo.state
        #expect(throws: GymError.self) { try repo.startRoutines(ids: ["a", "missing"]) }
        #expect(repo.state == before)
        #expect(throws: GymError.self) { try repo.startRoutines(ids: ["a", "a"]) }
        #expect(repo.state == before)
        try repo.startRoutines(ids: ["a", "b"], bodyweight: 70)
        #expect(repo.state.backup.active?.raw["routineIds"]?.array == [.string("a"), .string("b")])
        #expect(repo.state.backup.active?.entries.map { $0.sets.count } == [2, 2])
        #expect(repo.state.backup.active?.entries.compactMap { $0.raw["rid"]?.string } == ["a", "b"])
        #expect(repo.state.backup.active?.raw["bw"]?.number == 70)
        #expect(try WorkoutRepository(fileURL: repo.fileURL).state == repo.state)
        try repo.completeActiveSet(entryIndex: 0, setIndex: 0)
        try repo.completeActiveSet(entryIndex: 1, setIndex: 0)
        try repo.finishRecordedWorkout()
        #expect(repo.state.backup.workouts.last?.entries.compactMap { $0.raw["rid"]?.string } == ["a", "b"])
    }
    @Test func historyTimingAndPersistedNumbersAreSafe() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let entry: [String: JSONValue] = ["id": .string("x"), "sets": .array([.object(["w": .number(20), "r": .number(8), "done": .bool(true), "at": .number(1_010_000)])])]
        #expect(throws: GymError.self) { try repo.logWorkout(name: "Future", date: Date(), durationMinutes: 30, entries: [entry]) }
        try repo.logWorkout(name: "Past", date: Date(timeIntervalSince1970: 1000), durationMinutes: 30, entries: [entry])
        let id = repo.state.backup.workouts[0].id
        try repo.updateWorkout(id: id, fields: ["start": .number(2_000_000), "end": .number(3_800_000)])
        #expect(repo.state.backup.workouts[0].entries[0].sets[0].raw["at"]?.number == 2_010_000)
        let before = repo.state
        #expect(throws: GymError.self) { try repo.updateWorkout(id: id, fields: ["end": .number(2_005_000)]) }
        #expect(throws: GymError.self) { try repo.updateWorkout(id: id, fields: ["d": .string("2026-02-31")]) }
        #expect(throws: GymError.self) { try repo.setValue(key: "huge", value: .number(1e40)) }
        #expect(repo.state == before)
        #expect(try WorkoutRepository(fileURL: repo.fileURL).state == before)
    }
}

extension EditingTests {
    @Test func formulaAndPlateCalculators() throws {
        #expect(LoadCalculators.oneRM(weight: 60,reps: 10) == 80)
        #expect(LoadCalculators.oneRM(weight: 100,reps: 1) == 100)
        #expect(LoadCalculators.oneRM(weight: 60,reps: 13) == nil)
        #expect(LoadCalculators.oneRM(weight: 60,reps: 10,formula: "weighted") != nil)
        #expect(LoadCalculators.oneRM(weight: 60,reps: 15,formula: "weighted",rir: 1) == nil)
        let plates = try LoadCalculators.plates(target: 100,bar: 20,inventory: [.init(weight:20,pairs:1),.init(weight:10,pairs:1)])
        #expect(plates.remainder == 20)
        #expect(plates.plates.count == 2)
    }
    @Test func appendSwapAndUndoAreAtomic() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        for id in ["a","b"] {
            try repo.upsert(collection: "routines",item: ["id": .string(id),"name": .string(id),"ex": .array([.object(["id": .string(id),"sets": .number(1),"reps": .number(8),"weight": .number(20)])])])
        }
        try repo.startRoutine(id: "a"); try repo.appendRoutine(id: "b")
        #expect(repo.state.backup.active?.entries.count == 2)
        let before = repo.state
        #expect(throws: GymError.self) { try repo.appendRoutine(id: "b") }
        #expect(repo.state == before)
        try repo.completeActiveSet(entryIndex: 0,setIndex: 0)
        try repo.uncompleteActiveSet(entryIndex: 0,setIndex: 0)
        #expect(repo.state.backup.active?.completedSetCount == 0)
        // Undoing a set does not stop the rest its completion started.
        #expect(repo.state.restDeadline != nil)
        try repo.replaceActiveEntry(entryIndex: 0,exerciseID: "x")
        #expect(repo.state.backup.active?.entries[0].sets.isEmpty == true)
        try repo.keepActiveEntryInRoutine(entryIndex: 0,routineID: "a")
        #expect(repo.state.backup.raw["routines"]?.array?.first?.object?["ex"]?.array?.count == 2)
    }
}

extension EditingTests {
    @Test func dumbbellDefaultIsStampedWithoutChangingPast() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.setValue(key: "dbLoad",value: .object(["x": .object(["mode": .string("each")])]))
        try repo.startWorkout(name: "A",exerciseIDs: ["x"])
        #expect(repo.state.backup.active?.entries[0].raw["target"]?.object?["dbLoad"]?.string == "each")
        try repo.setValue(key: "dbLoad",value: .object(["x": .object(["mode": .string("total")])]))
        #expect(repo.state.backup.active?.entries[0].raw["target"]?.object?["dbLoad"]?.string == "each")
        try repo.addActiveEntry(exerciseID: "x")
        #expect(repo.state.backup.active?.entries[1].raw["target"]?.object?["dbLoad"]?.string == "total")
    }
}

extension EditingTests {
    @Test func oneRMMatchesUpstreamFormulaFixtures() {
        // Actual upstream onerm.js at pinned commit, executed in Node on 2026-10-31.
        let expected: [String: Double] = ["epley":80,"brzycki":80,"lombardi":75.5,"oconner":75,"mayhew":78.6,"wathan":80.8,"lander":80.4,"weighted":83.2]
        for (formula,value) in expected {
            #expect(LoadCalculators.oneRM(weight:60,reps:10,formula:formula,rir:2) == value)
        }
    }
}

extension EditingTests {
    @Test func explicitSameDayReplacementCarriesMediaAndKeepsOtherSessions() throws {
        let repo = try repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let original = #"{"workouts":[{"id":"old","name":"Original","d":"1970-01-01","start":1000000,"end":2000000,"media":[{"id":"photo"}],"note":"keep me","entries":[{"id":"x","sets":[{"w":20,"r":8,"done":true}]}]},{"id":"other","name":"Other","d":"1970-01-01","entries":[]}]}"#
        try repo.importBackup(Data(original.utf8))
        let entry:[String:JSONValue] = ["id":.string("x"),"sets":.array([.object(["w":.number(30),"r":.number(5),"done":.bool(true)])])]
        try repo.logWorkout(name:"Replacement",date:Date(timeIntervalSince1970:1000),durationMinutes:10,entries:[entry],replacingID:"old")
        #expect(repo.state.backup.workouts.count == 2)
        #expect(repo.state.backup.workouts.contains(where:{$0.id=="other"}))
        let replaced=repo.state.backup.workouts.first(where:{$0.name=="Replacement"})!
        #expect(replaced.id == "old") // LocalMedia owner remains workout:old.
        #expect(replaced.raw["note"]?.string=="keep me")
        #expect(replaced.raw["media"]?.array?.count==1)
        try repo.upsert(collection:"routines",item:["id":.string("r"),"ex":.array([])])
        try repo.keepWorkoutEntryInRoutine(workoutID:replaced.id,entryIndex:0,routineID:"r")
        #expect(repo.state.backup.raw["routines"]?.array?.first?.object?["ex"]?.array?.count==1)
    }
}
