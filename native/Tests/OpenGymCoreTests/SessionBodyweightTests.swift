// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore
struct SessionBodyweightTests {
    @Test func weighInIsOptionalAndInvalidInputDoesNotStart()throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
        defer{try? FileManager.default.removeItem(at:url.deletingLastPathComponent())}
        let repo=try WorkoutRepository(fileURL:url)
        #expect(throws:GymError.self){try repo.startWorkout(name:"Test",exerciseIDs:["x"],bodyweight:.infinity)}
        #expect(repo.state.backup.active==nil)
        try repo.startWorkout(name:"Test",exerciseIDs:["x"],bodyweight:72.5)
        #expect(repo.state.backup.active?.raw["bw"]?.number==72.5)
        #expect(try WorkoutRepository(fileURL:url).state==repo.state)
        #expect(repo.state.backup.raw["bodyweight"]==nil)
        try repo.cancelWorkout();try repo.startWorkout(name:"Skip",exerciseIDs:["x"])
        #expect(repo.state.backup.active?.raw["bw"] == .null)
    }
    @Test func routineAndRepeatNeverReuseOldBodyweightImplicitly()throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
        defer{try? FileManager.default.removeItem(at:url.deletingLastPathComponent())}
        let repo=try WorkoutRepository(fileURL:url)
        try repo.upsert(collection:"routines",item:["id":.string("r"),"name":.string("r"),"ex":.array([.object(["id":.string("x"),"sets":.number(1),"reps":.number(8),"weight":.number(20)])])])
        try repo.startRoutine(id:"r",bodyweight:70)
        #expect(repo.state.backup.active?.raw["bw"]?.number==70)
        try repo.completeActiveSet(entryIndex:0,setIndex:0)
        let id=repo.state.backup.active!.id
        try repo.finishRecordedWorkout()
        try repo.repeatWorkout(id:id)
        #expect(repo.state.backup.active?.raw["bw"] == .null)
        try repo.cancelWorkout();try repo.repeatWorkout(id:id,bodyweight:71)
        #expect(repo.state.backup.active?.raw["bw"]?.number==71)
    }
}
