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
    @Test func longCardioDoesNotLookLikeForgottenBreak() {
        let raw:[String:JSONValue] = ["id":.string("x"),"entries":.array([.object(["id":.string("x"),"sets":.array([
            .object(["done":.bool(true),"at":.number(1000),"w":.number(20),"r":.number(8)]),
            .object(["done":.bool(true),"at":.number(1_801_000),"min":.number(30),"mode":.string("cardio")])
        ])])])]
        #expect(WorkoutRepository.sessionEnd(Workout(raw:raw),now:1_810_000)==1_810_000)
    }
}
