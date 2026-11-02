import Foundation
import Testing
@testable import OpenGymCore

struct FreshAuditTests {
    private func repo() throws -> WorkoutRepository {
        try WorkoutRepository(fileURL:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json"))
    }
    @Test func activeTimedAndCardioPrescriptionsRoundTrip() throws {
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.upsert(collection:"routines",item:["id":.string("r"),"ex":.array([])])
        try repo.startWorkout(name:"Modes",exerciseIDs:["time","cardio"])
        try repo.addActiveSet(entryIndex:0, fields:["unit":.string("seconds"),"seconds":.number(45),"w":.number(5)])
        try repo.addActiveSet(entryIndex:1, fields:["mode":.string("cardio"),"min":.number(12),"speed":.number(6),"incline":.number(3)])
        try repo.keepActiveEntryInRoutine(entryIndex:0,routineID:"r")
        try repo.keepActiveEntryInRoutine(entryIndex:1,routineID:"r")
        try repo.cancelWorkout(); try repo.startRoutine(id:"r")
        let rows = repo.state.backup.active!.entries.map { $0.sets[0].raw }
        #expect(rows[0]["mode"] == .string("time")); #expect(rows[0]["sec"] == .number(45)); #expect(rows[0]["w"] == .number(5))
        #expect(rows[1]["mode"] == .string("cardio")); #expect(rows[1]["min"] == .number(12)); #expect(rows[1]["incline"] == .number(3))
    }
    @Test func savedTimedPrescriptionUsesDurationAlias() throws {
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.importBackup(Data(#"{"workouts":[{"id":"w","d":"1970-01-01","name":"Time","entries":[{"id":"x","sets":[{"unit":"seconds","durationSec":75,"w":2,"done":true}]}]}],"routines":[{"id":"r","ex":[]}]}"#.utf8))
        try repo.keepWorkoutEntryInRoutine(workoutID:"w",entryIndex:0,routineID:"r"); try repo.startRoutine(id:"r")
        #expect(repo.state.backup.active?.entries[0].sets[0].raw["sec"] == .number(75))
    }
    @Test func complexRoutineConversionIsAtomic() throws {
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.upsert(collection:"routines",item:["id":.string("r"),"ex":.array([])])
        try repo.startWorkout(name:"Drop",exerciseIDs:["x"])
        try repo.addActiveSet(entryIndex:0,fields:["w":.number(20),"r":.number(8),"type":.string("dropset"),"drops":.array([.object(["w":.number(10),"r":.number(6)])])])
        let before = repo.state
        #expect(throws:GymError.self) { try repo.keepActiveEntryInRoutine(entryIndex:0,routineID:"r") }
        #expect(repo.state == before)
    }
    @Test func unknownWeightShapesRefuseUnitChangeWithoutMutation() throws {
        for fragment in [#""routines":[{"id":"r","ex":{"future":[1]}}]"#, #""rateGoal":{"by":"w","lo":"future","hi":2}"#, #""barWeights":[20]"#, #""targetW":"future""#] {
            let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
            try repo.importBackup(Data(("{\"unit\":\"kg\",\"workouts\":[]," + fragment + "}").utf8))
            let before = repo.state; let bytes = try repo.exportBackup()
            #expect(throws:GymError.self) { try repo.changeUnit(to:"lb") }
            #expect(repo.state == before); #expect(try repo.exportBackup() == bytes)
            #expect(try WorkoutRepository(fileURL:repo.fileURL).state == before)
        }
    }
    @Test func nestedPreferenceEditsPreserveUnknownFields() throws {
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.importBackup(Data(#"{"workouts":[],"dayNotes":{"1970-01-01":{"text":"old","future":{"x":1}}},"dbLoad":{"x":{"mode":"as","future":[1,2]}}}"#.utf8))
        try repo.setDayNote(day:"1970-01-01",tag:"rest",text:"new")
        #expect(repo.state.backup.raw["dayNotes"]?.object?["1970-01-01"]?.object?["future"] == .object(["x":.number(1)]))
        try repo.setDayNote(day:"1970-01-01",tag:"",text:"",clear:true)
        #expect(repo.state.backup.raw["dayNotes"]?.object?["1970-01-01"]?.object?["future"] != nil)
        #expect(repo.state.backup.raw["dayNotes"]?.object?["1970-01-01"]?.object?["text"] == nil)
        try repo.setExerciseDumbbellLoad(exerciseID:"x",mode:"each")
        #expect(repo.state.backup.raw["dbLoad"]?.object?["x"]?.object?["future"] == .array([.number(1),.number(2)]))
    }
    @Test func malformedPreferenceContainersRemainUntouched() throws {
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.importBackup(Data(#"{"workouts":[],"dayNotes":[1],"dbLoad":{"x":"future"},"barWeights":[20]}"#.utf8))
        let before = repo.state
        #expect(throws:GymError.self) { try repo.setDayNote(day:"1970-01-01",tag:"",text:"new") }
        #expect(throws:GymError.self) { try repo.setExerciseDumbbellLoad(exerciseID:"x",mode:"each") }
        #expect(throws:GymError.self) { try repo.setExerciseBarWeight(exerciseID:"x",weight:20) }
        #expect(repo.state == before)
    }
    @Test func bilateralHistoryCompletionStaysConsistent() throws {
        let row:[String:JSONValue] = ["done":.bool(true),"at":.number(1000),"sides":.object(["L":.object(["done":.bool(true),"at":.number(1000),"w":.number(10),"r":.number(5)]),"R":.object(["done":.bool(true),"at":.number(1000),"w":.number(10),"r":.number(5)])])]
        let undone = SetSemantics.settingCompletion(row,done:false)
        try SetSemantics.validateCompletionConsistency(undone)
        #expect(SetSemantics.volume(undone) == 0)
        #expect(undone["sides"]?.object?["L"]?.object?["at"] == nil)
        var partial = row
        partial["done"] = .bool(false)
        var sides = partial["sides"]!.object!
        var right = sides["R"]!.object!; right["done"] = .bool(false); sides["R"] = .object(right)
        partial["sides"] = .object(sides)
        try SetSemantics.validateCompletionConsistency(partial)
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.logWorkout(name:"Partial",date:Date(timeIntervalSince1970:0),durationMinutes:1,entries:[["id":.string("x"),"sets":.array([.object(partial)])]])
        #expect(repo.state.backup.workouts.first?.completedSetCount == 1)
        var inconsistent = row; inconsistent["done"] = .bool(false)
        let before = repo.state
        #expect(throws:GymError.self) { try repo.logWorkout(name:"Invalid",date:Date(timeIntervalSince1970:0),durationMinutes:1,entries:[["id":.string("x"),"sets":.array([.object(inconsistent)])]]) }
        #expect(repo.state == before)
    }
}

extension FreshAuditTests {
    @Test func nullableTargetsAndTimedIncrementsSurviveUnitChange() throws {
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.importBackup(Data(#"{"unit":"kg","workouts":[{"id":"w","d":"1970-01-01","entries":[{"id":"x","target":null,"planned":null,"sets":[{"w":20,"r":8,"done":true}]}]}],"routines":[{"id":"r","ex":[{"id":"x","unit":"seconds","sec":30,"inc":5}]}]}"#.utf8))
        try repo.changeUnit(to:"lb")
        #expect(repo.state.backup.workouts[0].entries[0].raw["target"] == .null)
        #expect(repo.state.backup.workouts[0].entries[0].sets[0].weight == 44)
        #expect(repo.state.backup.raw["routines"]?.array?[0].object?["ex"]?.array?[0].object?["inc"] == .number(5))
    }
    @Test func unknownRepetitionIncrementRefusesUnitChange() throws {
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.importBackup(Data(#"{"unit":"kg","workouts":[],"routines":[{"id":"r","ex":[{"id":"x","mode":"reps","inc":"future"}]}]}"#.utf8))
        let before = repo.state
        #expect(throws:GymError.self) {try repo.changeUnit(to:"lb")}; #expect(repo.state == before)
    }
    @Test func progressPhotoIndexNeverDropsUnknownRows() throws {
        let id = UUID().uuidString
        let row:JSONValue = .object(["id":.string(id),"future":.array([.number(1)])])
        #expect(try ProgressPhotoIndex.validated(.array([row]))[0]["future"] == .array([.number(1)]))
        for bad in [JSONValue.object(["future":.number(1)]), .array([row,.string("future")]), .array([row,row]), .array([.object(["id":.string("../bad")])])] {
            #expect(throws:GymError.self) {try ProgressPhotoIndex.validated(bad)}
        }
    }
}

extension FreshAuditTests {
    @Test func laterUnknownModeCannotBeCollapsedIntoRoutine() throws {
        let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
        try repo.importBackup(Data(#"{"workouts":[],"active":{"id":"w","d":"1970-01-01","entries":[{"id":"x","sets":[{"w":20,"r":8},{"mode":"future","w":20,"r":8}]}]},"routines":[{"id":"r","ex":[]}]}"#.utf8))
        let before = repo.state
        #expect(throws:GymError.self) { try repo.keepActiveEntryInRoutine(entryIndex:0,routineID:"r") }
        #expect(repo.state == before)
    }
    @Test func unknownNestedWeightShapesRefuseUnitChange() throws {
        for fragment in [#""sides":{"L":{"w":10},"R":"future"}"#, #""sides":[1]"#, #""drops":{"future":1}"#, #""drops":["future"]"#] {
            let repo = try repo(); defer { try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent()) }
            let json = "{\"unit\":\"kg\",\"workouts\":[{\"id\":\"w\",\"d\":\"1970-01-01\",\"entries\":[{\"id\":\"x\",\"sets\":[{\"w\":20,\"r\":8," + fragment + "}]}]}]}"
            try repo.importBackup(Data(json.utf8)); let before = repo.state
            #expect(throws:GymError.self) {try repo.changeUnit(to:"lb")}; #expect(repo.state == before)
        }
    }
}
