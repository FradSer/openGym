import Foundation
import Testing
@testable import OpenGymCore
struct TimerTests {
    @Test func timerSurvivesRecoveryPauseResumeAndReorder() throws {
        let repo=try EditingTests().repository();defer{try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent())}
        let now=Date(timeIntervalSince1970:1800000000)
        try repo.startWorkout(name:"Timed",exerciseIDs:["x","y"],now:now)
        try repo.addActiveSet(entryIndex:0,fields:["mode":.string("time"),"sec":.number(30),"w":.number(0)])
        try repo.beginSetTimer(entryIndex:0,setIndex:0,now:now)
        try repo.pauseSetTimer(now:now.addingTimeInterval(10))
        let recovered=try WorkoutRepository(fileURL:repo.fileURL)
        #expect(recovered.setTimerElapsed(now:now.addingTimeInterval(100))==10)
        try recovered.resumeSetTimer(now:now.addingTimeInterval(100))
        try recovered.reorderActiveEntry(from:0,to:1)
        try recovered.finishSetTimer(now:now.addingTimeInterval(120))
        #expect(recovered.state.backup.active?.entries[1].sets[0].raw["sec"]?.number==30)
        #expect(recovered.state.backup.active?.entries[1].sets[0].done==true)
        #expect(recovered.state.backup.raw["nativeSetTimer"] == .null)
        let after=recovered.state
        #expect(throws:GymError.self){try recovered.finishSetTimer(now:now.addingTimeInterval(121))}
        #expect(recovered.state==after)
    }
    @Test func exerciseRestAndWarmupOverridesFollowPlan() throws {
        let repo = try EditingTests().repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let now = Date(timeIntervalSince1970: 1800000000)
        let json = #"{"workouts":[],"restSec":90,"warmupRestSec":30,"active":{"id":"w","start":1800000000000,"entries":[{"id":"x","target":{"restSec":120,"warmupRestSec":20},"sets":[{"w":10,"r":8,"done":false,"phase":"warmup"},{"w":15,"r":8,"done":false,"phase":"warmup"},{"w":20,"r":8,"done":false}]}]}}"#
        try repo.importBackup(Data(json.utf8))
        try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
        #expect(repo.restRemaining(now: now) == 20)
        try repo.completeActiveSet(entryIndex: 0, setIndex: 1, now: now)
        #expect(repo.restRemaining(now: now) == 120)
        try repo.completeActiveSet(entryIndex: 0, setIndex: 2, now: now)
        #expect(repo.restRemaining(now: now) == 120)
    }
    @Test func removedTimedSetCannotWriteReplacement() throws {
        let repo=try EditingTests().repository();defer{try? FileManager.default.removeItem(at:repo.fileURL.deletingLastPathComponent())}
        let now=Date(timeIntervalSince1970:1800000000)
        try repo.startWorkout(name:"Timed",exerciseIDs:["x"],now:now)
        try repo.addActiveSet(entryIndex:0,fields:["mode":.string("cardio"),"min":.number(1)])
        try repo.beginSetTimer(entryIndex:0,setIndex:0,now:now)
        try repo.deleteActiveSet(entryIndex:0,setIndex:0)
        try repo.addActiveSet(entryIndex:0,fields:["mode":.string("cardio"),"min":.number(1)])
        let before=repo.state
        #expect(throws:GymError.self){try repo.finishSetTimer(now:now.addingTimeInterval(60))}
        #expect(repo.state==before)
        try repo.cancelWorkout()
        #expect(repo.state.backup.raw["nativeSetTimer"] == .null)
    }
}
extension TimerTests {
    @Test func finishedTimedRowsDiscardSessionOnlyFields() throws {
        let repo = try EditingTests().repository(); defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let json = """
        {"workouts":[],"active":{"id":"w","name":"Hold","start":1000000,"entries":[{"id":"x","target":{"mode":"time"},"sets":[{"mode":"time","sec":28,"planSec":45,"done":true,"weightOrigin":"manual","restSec":90},{"mode":"time","sec":3,"planSec":30,"done":false}]}]}}
        """
        try repo.importBackup(Data(json.utf8))
        try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 1100))
        let rows = repo.state.backup.workouts[0].entries[0].sets
        #expect(rows[0].raw["sec"]?.number == 28)
        #expect(rows[1].raw["sec"]?.number == 30)
        #expect(rows.allSatisfy { $0.raw["planSec"] == nil && $0.raw["weightOrigin"] == nil && $0.raw["restSec"] == nil })
    }
    @Test func longCardioDoesNotLookLikeForgottenBreak() {
        let raw:[String:JSONValue] = ["id":.string("x"),"entries":.array([.object(["id":.string("x"),"sets":.array([
            .object(["done":.bool(true),"at":.number(1000),"w":.number(20),"r":.number(8)]),
            .object(["done":.bool(true),"at":.number(1_801_000),"min":.number(30),"mode":.string("cardio")])
        ])])])]
        #expect(WorkoutRepository.sessionEnd(Workout(raw:raw),now:1_810_000)==1_810_000)
    }
}

extension TimerTests {
    @Test func supersetGroupRestUsesLongestMemberAndWarmupRules() throws {
        let repo = try EditingTests().repository()
        defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let json = #"{"workouts":[],"restSec":90,"warmupRestSec":30,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","sg":"g","target":{"restSec":180},"sets":[{"w":20,"r":8,"done":false}]},{"id":"b","sg":"g","target":{"restSec":45},"sets":[{"w":20,"r":8,"done":false}]},{"id":"c","target":{"restSec":150,"warmupRestSec":20},"sets":[{"phase":"warmup","w":10,"r":8,"done":false},{"phase":"warmup","w":15,"r":8,"done":false},{"w":20,"r":8,"done":false}]}]}}"#
        try repo.importBackup(Data(json.utf8))
        try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
        // The superset group [0,1] rests for the longest member, 180 seconds.
        #expect(repo.restRemaining(now: now) == 180)
        try repo.completeActiveSet(entryIndex: 2, setIndex: 0, now: now)
        // Between two ramp sets the exercise's own warm-up rest wins (20), ahead
        // of the profile's 30; this also proves the profile fallback is wired.
        #expect(repo.restRemaining(now: now) == 20)
        try repo.completeActiveSet(entryIndex: 2, setIndex: 1, now: now)
        // The last ramp set leads into the first work set and uses the work rest.
        #expect(repo.restRemaining(now: now) == 150)
    }
}
