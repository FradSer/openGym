import Foundation
import Testing
@testable import OpenGymCore
struct TimerTests {
    /// A repository holding `json` (empty: a fresh one), removed again once `body` returns.
    private func withRepo(_ json: String = "", now: Date = Date(timeIntervalSince1970: 1_800_000_000),
                          _ body: (WorkoutRepository, Date) throws -> Void) throws {
        let repo = try EditingTests().repository()
        defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        if !json.isEmpty { try repo.importBackup(Data(json.utf8)) }
        try body(repo, now)
    }

    @Test func timerSurvivesRecoveryPauseResumeAndReorder() throws {
        try withRepo { repo, now in
            try repo.startWorkout(name: "Timed", exerciseIDs: ["x", "y"], now: now)
            try repo.addActiveSet(entryIndex: 0, fields: ["mode": .string("time"), "sec": .number(30), "w": .number(0)])
            try repo.beginSetTimer(entryIndex: 0, setIndex: 0, now: now)
            try repo.pauseSetTimer(now: now.addingTimeInterval(10))
            let recovered = try WorkoutRepository(fileURL: repo.fileURL)
            #expect(recovered.setTimerElapsed(now: now.addingTimeInterval(100)) == 10)
            try recovered.resumeSetTimer(now: now.addingTimeInterval(100))
            try recovered.reorderActiveEntry(from: 0, to: 1)
            try recovered.finishSetTimer(now: now.addingTimeInterval(120))
            #expect(recovered.state.backup.active?.entries[1].sets[0].raw["sec"]?.number == 30)
            #expect(recovered.state.backup.active?.entries[1].sets[0].done == true)
            #expect(recovered.state.backup.raw["nativeSetTimer"] == .null)
            let after = recovered.state
            #expect(throws: GymError.self) { try recovered.finishSetTimer(now: now.addingTimeInterval(121)) }
            #expect(recovered.state == after)
        }
    }

    @Test func exerciseRestAndWarmupOverridesFollowPlan() throws {
        try withRepo(#"{"workouts":[],"restSec":90,"warmupRestSec":30,"active":{"id":"w","start":1800000000000,"entries":[{"id":"x","target":{"restSec":120,"warmupRestSec":20},"sets":[{"w":10,"r":8,"done":false,"phase":"warmup"},{"w":15,"r":8,"done":false,"phase":"warmup"},{"w":20,"r":8,"done":false}]}]}}"#) { repo, now in
            try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
            #expect(repo.restRemaining(now: now) == 20)
            try repo.completeActiveSet(entryIndex: 0, setIndex: 1, now: now)
            #expect(repo.restRemaining(now: now) == 120)
            // The closing set of the last exercise has nothing left to time, so no rest starts.
            try repo.completeActiveSet(entryIndex: 0, setIndex: 2, now: now)
            #expect(repo.restRemaining(now: now) == 0)
            #expect(repo.state.restDeadline == nil)
        }
    }

    @Test func removedTimedSetCannotWriteReplacement() throws {
        try withRepo { repo, now in
            try repo.startWorkout(name: "Timed", exerciseIDs: ["x"], now: now)
            try repo.addActiveSet(entryIndex: 0, fields: ["mode": .string("cardio"), "min": .number(1)])
            try repo.beginSetTimer(entryIndex: 0, setIndex: 0, now: now)
            try repo.deleteActiveSet(entryIndex: 0, setIndex: 0)
            try repo.addActiveSet(entryIndex: 0, fields: ["mode": .string("cardio"), "min": .number(1)])
            let before = repo.state
            #expect(throws: GymError.self) { try repo.finishSetTimer(now: now.addingTimeInterval(60)) }
            #expect(repo.state == before)
            try repo.cancelWorkout()
            #expect(repo.state.backup.raw["nativeSetTimer"] == .null)
        }
    }

    @Test func finishedTimedRowsDiscardSessionOnlyFields() throws {
        try withRepo(#"{"workouts":[],"active":{"id":"w","name":"Hold","start":1000000,"entries":[{"id":"x","target":{"mode":"time"},"sets":[{"mode":"time","sec":28,"planSec":45,"done":true,"weightOrigin":"manual","restSec":90},{"mode":"time","sec":3,"planSec":30,"done":false}]}]}}"#) { repo, _ in
            try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 1100))
            let rows = repo.state.backup.workouts[0].entries[0].sets
            #expect(rows[0].raw["sec"]?.number == 28)
            #expect(rows[1].raw["sec"]?.number == 30)
            #expect(rows.allSatisfy { $0.raw["planSec"] == nil && $0.raw["weightOrigin"] == nil && $0.raw["restSec"] == nil })
        }
    }

    @Test func longCardioDoesNotLookLikeForgottenBreak() {
        let raw:[String:JSONValue] = ["id":.string("x"),"entries":.array([.object(["id":.string("x"),"sets":.array([
            .object(["done":.bool(true),"at":.number(1000),"w":.number(20),"r":.number(8)]),
            .object(["done":.bool(true),"at":.number(1_801_000),"min":.number(30),"mode":.string("cardio")])
        ])])])]
        #expect(WorkoutRepository.sessionEnd(Workout(raw:raw),now:1_810_000)==1_810_000)
    }

    // Given sg="g1" with two exercises of two sets each; When exercise 0's first set is ticked;
    // Then the marker moves to exercise 1 and no rest starts; When exercise 1's first set is
    // ticked; Then the round's rest starts and the marker wraps.
    @Test func supersetCompletionAdvancesMarkerAndRoundsRest() throws {
        try withRepo(#"{"workouts":[],"restSec":90,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","sg":"g1","target":{"restSec":180},"sets":[{"w":20,"r":8,"done":false},{"w":20,"r":8,"done":false}]},{"id":"b","sg":"g1","target":{"restSec":45},"sets":[{"w":20,"r":8,"done":false},{"w":20,"r":8,"done":false}]}]}}"#) { repo, now in
            let first = try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
            #expect(first?.nextEntry == 1)
            #expect(repo.state.backup.active?.raw["cur"]?.number == 1)
            #expect(repo.restRemaining(now: now) == 0)
            #expect(repo.state.restDeadline == nil)
            let second = try repo.completeActiveSet(entryIndex: 1, setIndex: 0, now: now.addingTimeInterval(60))
            #expect(second?.nextEntry == 0)
            #expect(second?.rest == .start(seconds: 180, kind: .superset))
            #expect(repo.state.backup.active?.raw["cur"]?.number == 0)
            #expect(repo.restRemaining(now: now.addingTimeInterval(60)) == 180)
            #expect(repo.state.restForEntry == 1)
            // The marker and the rest owner survive a reload.
            #expect(try WorkoutRepository(fileURL: repo.fileURL).state == repo.state)
            // A set that was already done is left exactly as it is.
            #expect(try repo.completeActiveSet(entryIndex: 1, setIndex: 0, now: now.addingTimeInterval(95)) == nil)
        }
    }

    // Given a superset with a 15 s gap, then a third exercise; When the group is worked through;
    // Then the gap times between members, the round rest after the round, and the transition rest
    // into the next exercise.
    @Test func gapRoundAndTransitionRestsFollowTargets() throws {
        try withRepo(#"{"workouts":[],"restSec":90,"nextRestSec":200,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","sg":"g1","target":{"sgGap":15,"restSec":120},"sets":[{"w":20,"r":8,"done":false},{"w":20,"r":8,"done":false}]},{"id":"b","sg":"g1","target":{"sgGap":15},"sets":[{"w":20,"r":8,"done":false}]},{"id":"c","sets":[{"w":20,"r":8,"done":false}]}]}}"#) { repo, now in
            try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
            #expect(repo.restRemaining(now: now) == 15)
            #expect(repo.state.backup.active?.raw["cur"]?.number == 1)
            try repo.completeActiveSet(entryIndex: 1, setIndex: 0, now: now.addingTimeInterval(20))
            #expect(repo.restRemaining(now: now.addingTimeInterval(20)) == 120)
            #expect(repo.state.backup.active?.raw["cur"]?.number == 0)
            let closing = try repo.completeActiveSet(entryIndex: 0, setIndex: 1, now: now.addingTimeInterval(400))
            #expect(closing?.unitDone == true)
            #expect(closing?.rest == .start(seconds: 200, kind: .exercise))
            #expect(repo.restRemaining(now: now.addingTimeInterval(400)) == 200)
            #expect(repo.state.backup.active?.raw["cur"]?.number == 0)
        }
    }

    // When a rest runs out, Cards and Focus move on by themselves: weighted work too unless the
    // profile turned that off, and only from the unit the rest was for while it is still on screen.
    @Test func advanceAfterRestMovesTheMarkerOnlyFromTheFinishedUnitOnScreen() throws {
        try withRepo(#"{"workouts":[],"restSec":90,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","sets":[{"w":20,"r":8,"done":false},{"w":20,"r":8,"done":false}]},{"id":"b","sets":[{"w":20,"r":8,"done":false}]},{"id":"c","sets":[{"w":20,"r":8,"done":false}]}]}}"#) { repo, now in
            try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
            #expect(try repo.advanceAfterRest(now: now.addingTimeInterval(91)) == nil)
            #expect(repo.state.backup.active?.raw["cur"]?.number == nil)
            try repo.completeActiveSet(entryIndex: 0, setIndex: 1, now: now.addingTimeInterval(100))
            #expect(try repo.advanceAfterRest(now: now.addingTimeInterval(191)) == 1)
            #expect(repo.state.backup.active?.raw["cur"]?.number == 1)
            // Already moved on: not dragged further.
            #expect(try repo.advanceAfterRest(now: now.addingTimeInterval(192)) == nil)
            // With the setting off, weighted work waits for Next.
            try repo.setValue(key: "autoNextExercise", value: .bool(false))
            try repo.completeActiveSet(entryIndex: 1, setIndex: 0, now: now.addingTimeInterval(200))
            #expect(try repo.advanceAfterRest(now: now.addingTimeInterval(291)) == nil)
            #expect(repo.state.backup.active?.raw["cur"]?.number == 1)
            // A timed exercise moves on whatever the setting says.
            try withRepo(#"{"workouts":[],"restSec":90,"autoNextExercise":false,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","target":{"mode":"time"},"sets":[{"mode":"time","sec":30,"done":false}]},{"id":"b","sets":[{"w":20,"r":8,"done":false}]}]}}"#) { timed, now in
                try timed.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
                #expect(try timed.advanceAfterRest(now: now.addingTimeInterval(91)) == 1)
            }
        }
    }

    // Given a set whose completion started the profile's rest; When it is undone; Then the rest
    // keeps counting down for the same entry, survives a reload, and re-completing the set
    // neither replaces nor restarts it. Once it has run out, a re-check fills the gap.
    @Test func undoKeepsTheRestItsCompletionStarted() throws {
        try withRepo(#"{"workouts":[],"restSec":90,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","sets":[{"w":20,"r":8,"done":false},{"w":20,"r":8,"done":false}]}]}}"#) { repo, now in
            try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
            let deadline = try #require(repo.state.restDeadline)
            try repo.uncompleteActiveSet(entryIndex: 0, setIndex: 0)
            #expect(repo.state.restDeadline == deadline)
            #expect(repo.state.restForEntry == 0)
            #expect(repo.restRemaining(now: now) == 90)
            #expect(try WorkoutRepository(fileURL: repo.fileURL).state.restDeadline == deadline)
            let again = try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now.addingTimeInterval(30))
            #expect(again?.isNew == false)
            #expect(again?.rest == .keep)
            #expect(repo.state.restDeadline == deadline)
            // The rest ran out ten seconds ago: the re-check times the break that is missing.
            try repo.uncompleteActiveSet(entryIndex: 0, setIndex: 0)
            let late = try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now.addingTimeInterval(100))
            #expect(late?.isNew == false)
            #expect(late?.rest == .start(seconds: 90, kind: .work))
            #expect(repo.restRemaining(now: now.addingTimeInterval(100)) == 90)
        }
    }

    // Given a per-side set (20 kg x 5 a side) on an exercise with a 20 s break between sides;
    // When the left side is ticked; Then the set stays open, the break runs and nothing else
    // moves; When the right side is ticked; Then the set counts done and takes the ordinary
    // rest into the next exercise. Ticking a side that is done changes nothing.
    @Test func perSideSetIsTickedOneSideAtATime() throws {
        try withRepo(#"{"workouts":[],"restSec":90,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","target":{"sideRestSec":20},"sets":[{"w":20,"r":10,"done":false,"sides":{"L":{"w":20,"r":5,"done":false},"R":{"w":20,"r":5,"done":false}}}]},{"id":"b","sets":[{"w":20,"r":8,"done":false}]}]}}"#) { repo, now in
            #expect(try repo.completeActiveSetSide(entryIndex: 0, setIndex: 0, side: "L", now: now) == nil)
            var row = try #require(repo.state.backup.active).entries[0].sets[0].raw
            #expect(row["done"]?.bool == false)
            #expect(row["sides"]?.object?["L"]?.object?["done"]?.bool == true)
            #expect(row["sides"]?.object?["R"]?.object?["done"]?.bool == false)
            #expect(row["r"]?.number == 10)
            #expect(row["at"]?.number == 1_800_000_000_000)
            #expect(repo.restRemaining(now: now) == 20)
            #expect(repo.state.restForEntry == 0)
            let deadline = repo.state.restDeadline
            #expect(try repo.completeActiveSetSide(entryIndex: 0, setIndex: 0, side: "L", now: now.addingTimeInterval(5)) == nil)
            #expect(repo.state.restDeadline == deadline)
            // The second side completes the set: the ordinary rest into the next exercise.
            let right = try repo.completeActiveSetSide(entryIndex: 0, setIndex: 0, side: "R", now: now.addingTimeInterval(25))
            #expect(right?.isNew == true)
            #expect(right?.unitDone == true)
            #expect(right?.rest == .start(seconds: 90, kind: .exercise))
            row = try #require(repo.state.backup.active).entries[0].sets[0].raw
            #expect(row["done"]?.bool == true)
            #expect(row["w"]?.number == 20)
            #expect(repo.restRemaining(now: now.addingTimeInterval(25)) == 90)
            // Undoing one side opens the set again and keeps the other; the rest keeps running.
            let before = repo.state.restDeadline
            try repo.uncompleteActiveSetSide(entryIndex: 0, setIndex: 0, side: "R")
            row = try #require(repo.state.backup.active).entries[0].sets[0].raw
            #expect(row["done"]?.bool == false)
            #expect(row["sides"]?.object?["L"]?.object?["done"]?.bool == true)
            #expect(repo.state.restDeadline == before)
            #expect(repo.state.restForEntry == 0)
            // Ticking it again is a re-check: no new rest while one is counting down.
            let again = try repo.completeActiveSetSide(entryIndex: 0, setIndex: 0, side: "R", now: now.addingTimeInterval(30))
            #expect(again?.isNew == false)
            #expect(again?.rest == .keep)
            #expect(repo.state.restDeadline == before)
            // Only L and R are sides.
            #expect(throws: GymError.self) { try repo.completeActiveSetSide(entryIndex: 0, setIndex: 0, side: "X") }
            #expect(throws: GymError.self) { try repo.completeActiveSetSide(entryIndex: 1, setIndex: 0, side: "L") }
        }
    }

    // The break between sides: a set's own rest stands in for it (#853), and "No timer" means none,
    // leaving a rest that is already running alone.
    @Test func sideBreakIsTheSetsOwnRestAndNoTimerMeansNone() throws {
        let sides = #""sides":{"L":{"w":20,"r":5,"done":false},"R":{"w":20,"r":5,"done":false}}"#
        try withRepo(#"{"workouts":[],"restSec":90,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","sets":[{"w":20,"r":10,"done":false,"restSec":45,"# + sides + #"},{"w":20,"r":10,"done":false,"restSec":0,"# + sides + #"}]}]}}"#) { repo, now in
            // Set 1's own rest is its break between sides, and its rest once both sides are done.
            try repo.completeActiveSetSide(entryIndex: 0, setIndex: 0, side: "L", now: now)
            #expect(repo.restRemaining(now: now) == 45)
            let first = try repo.completeActiveSetSide(entryIndex: 0, setIndex: 0, side: "R", now: now.addingTimeInterval(50))
            #expect(first?.rest == .start(seconds: 45, kind: .work))
            // Set 2 asks for no timer at all: no break between its sides, and the rest from set 1
            // keeps running until the set is done, when "No timer" stops it.
            let deadline = repo.state.restDeadline
            #expect(try repo.completeActiveSetSide(entryIndex: 0, setIndex: 1, side: "R", now: now.addingTimeInterval(60)) == nil)
            #expect(repo.state.restDeadline == deadline)
            #expect(repo.restRemaining(now: now.addingTimeInterval(60)) == 35)
            let second = try repo.completeActiveSetSide(entryIndex: 0, setIndex: 1, side: "L", now: now.addingTimeInterval(70))
            #expect(second?.unitDone == true)
            #expect(second?.workoutDone == true)
            #expect(second?.rest == .stop)
            #expect(repo.state.restDeadline == nil)
        }
    }

    // A timed per-side hold (a side plank's left, then its right): the first side rests the
    // short switch pause and moves nothing; the second takes the set's rest into the next one.
    @Test func timedPerSideHoldRestsBetweenSidesOnly() throws {
        try withRepo(#"{"workouts":[],"restSec":90,"active":{"id":"w","start":1800000000000,"entries":[{"id":"a","target":{"mode":"time"},"sets":[{"mode":"time","sec":30,"side":"L","done":false},{"mode":"time","sec":30,"side":"R","done":false}]},{"id":"b","sets":[{"w":20,"r":8,"done":false}]}]}}"#) { repo, now in
            let left = try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: now)
            #expect(left?.isNew == true)
            #expect(left?.nextEntry == nil)
            #expect(left?.rest == .start(seconds: 10, kind: .work))
            #expect(repo.restRemaining(now: now) == 10)
            #expect(repo.state.backup.active?.raw["cur"]?.number == nil)
            // The pause is not the end of the unit: Cards stays on the hold.
            #expect(try repo.advanceAfterRest(now: now.addingTimeInterval(11)) == nil)
            let right = try repo.completeActiveSet(entryIndex: 0, setIndex: 1, now: now.addingTimeInterval(12))
            #expect(right?.unitDone == true)
            #expect(right?.rest == .start(seconds: 90, kind: .exercise))
            #expect(try repo.advanceAfterRest(now: now.addingTimeInterval(103)) == 1)
        }
    }
}
