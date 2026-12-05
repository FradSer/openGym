import Foundation
import Testing
@testable import OpenGymCore

struct CoreTests {
    func file() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("state.json")
    }
    func fixture() throws -> Data {
        try Data(contentsOf: Bundle.module.url(forResource: "backup", withExtension: "json", subdirectory: "Fixtures")!)
    }
    @Test func perSetProgressPreservesWorkingSetNumbersAndFormula() throws {
        let json = """
        {"workouts":[{"id":"w","d":"2026-08-08","entries":[{"id":"x","sets":[{"w":20,"r":5,"done":true,"phase":"warmup"},{"w":60,"r":8,"done":true},{"w":60,"r":8,"done":false}]},{"id":"x","sets":[{"w":50,"r":6,"done":true}]}]}]}
        """
        let workouts = try OpenGymBackup.decode(Data(json.utf8)).workouts
        let reps = PerSetProgress.points(workouts: workouts, exerciseID: "x", metric: .reps)
        #expect(reps.map(\.number) == [1, 3])
        #expect(reps.map(\.value) == [8, 6])
        let estimates = PerSetProgress.points(workouts: workouts, exerciseID: "x", metric: .oneRM, formula: "brzycki")
        #expect(estimates.first?.value == LoadCalculators.oneRM(weight: 60, reps: 8, formula: "brzycki"))
        #expect(PerSetProgress.points(workouts: workouts, exerciseID: "other", metric: .weight).isEmpty)
    }
    @Test func importPreservesUnknownFields() throws {
        let input = try fixture(); let backup = try OpenGymBackup.decode(input)
        #expect(backup.workouts.count == 1)
        #expect(backup.unit == "lb")
        #expect(try JSONDecoder().decode(JSONValue.self, from: backup.encoded()) == JSONDecoder().decode(JSONValue.self, from: input))
    }
    @Test func fullLocalLifecycleAndRecovery() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        let start = Date(timeIntervalSince1970: 1800000000)
        try repo.startWorkout(name: "Push", exerciseIDs: ["0025", "0031"], now: start)
        try repo.addSet(entryIndex: 0, weight: 60, reps: 8)
        try repo.addSet(entryIndex: 0, weight: 60, reps: 8)
        try repo.addSet(entryIndex: 1, weight: 20, reps: 5)
        try repo.completeSet(entryIndex: 0, setIndex: 0, now: start.addingTimeInterval(30))
        let restored = try WorkoutRepository(fileURL: url)
        #expect(restored.state == repo.state)
        #expect(restored.restRemaining(now: start.addingTimeInterval(60)) == 60)
        #expect(restored.restRemaining(now: start.addingTimeInterval(300)) == 0)
        try restored.finishWorkout(now: start.addingTimeInterval(80))
        let final = try WorkoutRepository(fileURL: url)
        #expect(final.state.backup.active == nil)
        #expect(final.state.restDeadline == nil)
        #expect(final.state.backup.workouts.count == 1)
        #expect(final.state.backup.workouts[0].entries.count == 1)
        #expect(final.state.backup.workouts[0].entries[0].sets.count == 2)
        #expect(final.state.backup.workouts[0].completedSetCount == 1)
    }
    @Test func freestyleCanStartEmptyAndAddExercisesLater() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        try repo.startWorkout(name: "Freestyle", exerciseIDs: [])
        #expect(repo.state.backup.active?.entries.isEmpty == true)
        try repo.addActiveEntry(exerciseID: "0025")
        #expect(repo.state.backup.active?.entries.first?.id == "0025")
        #expect(try WorkoutRepository(fileURL: url).state == repo.state)
    }
    @Test func duplicateCompletionDoesNotResetTimer() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url); let now = Date()
        try repo.startWorkout(name: "A", exerciseIDs: ["0025"], now: now)
        try repo.addSet(entryIndex: 0, weight: 0, reps: 10)
        try repo.completeSet(entryIndex: 0, setIndex: 0, now: now)
        let before = repo.state
        try repo.completeSet(entryIndex: 0, setIndex: 0, now: now.addingTimeInterval(10))
        #expect(repo.state == before)
    }
    @Test func unfinishedAndInvalidActionsDoNotMutate() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        #expect(throws: GymError.self) { try repo.startWorkout(name: "", exerciseIDs: []) }
        #expect(throws: GymError.self) { try repo.addSet(entryIndex: 0, weight: 5, reps: 1) }
        try repo.startWorkout(name: "A", exerciseIDs: ["0025"])
        let before = repo.state
        #expect(throws: GymError.self) { try repo.finishWorkout() }
        #expect(throws: GymError.self) { try repo.startWorkout(name: "B", exerciseIDs: ["0031"]) }
        #expect(throws: GymError.self) { try repo.importBackup(fixture()) }
        #expect(throws: GymError.self) { try repo.addSet(entryIndex: 99, weight: 5, reps: 1) }
        #expect(throws: GymError.self) { try repo.addSet(entryIndex: 0, weight: .nan, reps: 1) }
        #expect(throws: GymError.self) { try repo.addSet(entryIndex: 0, weight: 5, reps: -1) }
        #expect(repo.state == before)
    }
    @Test func malformedBackupRejectedAtomically() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url); try repo.importBackup(fixture())
        let before = repo.state; let bytes = try Data(contentsOf: url)
        for text in ["[]", "{}", "{\"workouts\":null}", "{\"workouts\":[{\"id\":\"x\",\"entries\":[{\"id\":\"a\",\"sets\":[{\"done\":\"yes\"}]}]}]}", "not json"] {
            #expect(throws: GymError.self) { try repo.importBackup(Data(text.utf8)) }
            #expect(repo.state == before)
            #expect(try Data(contentsOf: url) == bytes)
        }
    }
    @Test func duplicateWorkoutIDRejected() throws {
        var backup = try OpenGymBackup.decode(fixture()).raw
        backup["workouts"] = .array([backup["workouts"]!.array![0], backup["workouts"]!.array![0]])
        #expect(throws: GymError.self) { try OpenGymBackup(raw: backup) }
    }
    @Test func advancedImportedSetsRemainIntactAndReadOnly() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        let json = """
        {"workouts":[],"active":{"id":"a","name":"Timed","entries":[{"id":"plank","target":{"mode":"time"},"sets":[{"sec":30,"done":true,"future":123}]}]}}
        """
        try repo.importBackup(Data(json.utf8))
        let before = repo.state
        #expect(repo.state.backup.active?.isEditable == false)
        #expect(throws: GymError.self) { try repo.addSet(entryIndex: 0, weight: 0, reps: 10) }
        #expect(throws: GymError.self) { try repo.finishWorkout() }
        #expect(repo.state == before)
        #expect(try OpenGymBackup.decode(repo.exportBackup()).raw["active"] == before.backup.raw["active"])
    }
    @Test func corruptedLocalFileIsNotOverwritten() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let data = Data("broken".utf8); try data.write(to: url)
        #expect(throws: GymError.self) { try WorkoutRepository(fileURL: url) }
        #expect(try Data(contentsOf: url) == data)
    }
    @Test func persistenceFailureDoesNotMutateMemory() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let before = repo.state
        #expect(throws: (any Error).self) { try repo.startWorkout(name: "A", exerciseIDs: ["0025"]) }
        #expect(repo.state == before)
    }
    @Test func cancelDoesNotDeleteHistory() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url); try repo.importBackup(fixture())
        let history = repo.state.backup.workouts
        try repo.startWorkout(name: "A", exerciseIDs: ["0025"])
        try repo.cancelWorkout()
        #expect(repo.state.backup.workouts == history)
        #expect(repo.state.backup.active == nil)
    }
    @Test func forgottenSessionDoesNotExtendOvernight() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url); let start = Date(timeIntervalSince1970: 1800000000)
        try repo.startWorkout(name: "A", exerciseIDs: ["0025"], now: start)
        try repo.addSet(entryIndex: 0, weight: 10, reps: 8)
        try repo.completeSet(entryIndex: 0, setIndex: 0, now: start.addingTimeInterval(60))
        try repo.finishWorkout(now: start.addingTimeInterval(86400))
        #expect(repo.state.backup.workouts[0].end == start.addingTimeInterval(60).timeIntervalSince1970 * 1000)
    }
}

extension CoreTests {
    @Test func unsafeNumericPrecisionIsRejected() throws {
        for number in ["9007199254740993", "0.12345678901234567890123456789", "1e100"] {
            let data = Data(#"{"workouts":[],"unknown":"#.utf8) + Data(number.utf8) + Data("}".utf8)
            #expect(throws: GymError.self) { try OpenGymBackup.decode(data) }
        }
        let valid = Data(#"{"workouts":[],"unknown":0.1}"#.utf8)
        #expect(try OpenGymBackup.decode(valid).raw["unknown"]?.number == 0.1)
    }
    @Test func inferredAdvancedModesAreReadOnly() {
        for target in [["unit": JSONValue.string("sec")], ["unit": .string("min")], ["mode": .string("cardio")]] {
            #expect(!WorkoutEntry(raw: ["id": .string("x"), "sets": .array([]), "target": .object(target)]).isEditable)
        }
        #expect(!WorkoutSet(raw: ["w": .number(0), "r": .number(5), "speed": .number(5)]).isEditable)
    }
    @Test func customSetRestAndNoInventedBestWeight() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        let data = Data(#"{"workouts":[],"restSec":90,"active":{"id":"a","start":1000,"entries":[{"id":"0017","sets":[{"w":40,"r":8,"done":false,"restSec":0},{"w":20,"r":8,"done":false,"restSec":45}]}]}}"#.utf8)
        try repo.importBackup(data)
        let now = Date(timeIntervalSince1970: 2)
        try repo.completeSet(entryIndex: 0, setIndex: 0, now: now)
        #expect(repo.restRemaining(now: now) == 0)
        try repo.completeSet(entryIndex: 0, setIndex: 1, now: now)
        #expect(repo.restRemaining(now: now) == 45)
        try repo.finishWorkout(now: now.addingTimeInterval(1))
        // Upstream bestWeightForEntry now resolves a real topW from completed work
        // rows. Assistance machine 0017 folds upward, so the least help (20) wins.
        #expect(repo.state.backup.workouts[0].entries[0].raw["topW"]?.number == 20)
    }
}

extension CoreTests {
    @Test func invalidTimestampsDoNotMutate() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        try repo.startWorkout(name: "A", exerciseIDs: ["0025"], now: Date(timeIntervalSince1970: 100))
        try repo.addSet(entryIndex: 0, weight: 20, reps: 8)
        let before = repo.state
        #expect(throws: GymError.self) { try repo.completeSet(entryIndex: 0, setIndex: 0, now: Date(timeIntervalSince1970: 1)) }
        #expect(repo.state == before)
        try repo.cancelWorkout()
        try repo.importBackup(Data(#"{"workouts":[],"active":{"id":"bad","start":1800000000000,"entries":[{"id":"0025","sets":[{"w":20,"r":8,"done":true,"at":1}]}]}}"#.utf8))
        let imported = repo.state
        #expect(throws: GymError.self) { try repo.finishWorkout(now: Date(timeIntervalSince1970: 1800000100)) }
        #expect(repo.state == imported)
    }
}

extension CoreTests {
    @Test func complexActiveCanExportCancelAndStart() throws {
        let url = try file(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        let input = Data(#"{"workouts":[],"active":{"id":"complex","entries":[{"id":"x","target":{"unit":"seconds"},"sets":[]}]}}"#.utf8)
        try repo.importBackup(input)
        #expect(repo.state.backup.active?.isEditable == false)
        let exported = try OpenGymBackup.decode(repo.exportBackup())
        #expect(exported.active?.id == "complex")
        try repo.cancelWorkout()
        try repo.startWorkout(name: "New", exerciseIDs: ["0025"])
        #expect(repo.state.backup.active?.name == "New")
        for unit in ["secs", "second", "seconds", "mins", "minute", "minutes", "unknown"] {
            #expect(!WorkoutEntry(raw: ["target": .object(["unit": .string(unit)])]).isEditable)
        }
        #expect(!WorkoutEntry(raw: ["target": .object(["speed": .number(5)])]).isEditable)
    }
}
