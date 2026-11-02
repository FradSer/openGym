// SPDX-License-Identifier: AGPL-3.0-or-later
import Testing
@testable import OpenGymCore
struct WorkoutNavigationTests {
    @Test func progressPreservesWarmupAndPartialSidesMeaning(){
        let e=WorkoutEntry(raw:["id":.string("a"),"sets":.array([.object(["phase":.string("warmup"),"done":.bool(false)]),.object(["done":.bool(true)])])])
        #expect(WorkoutNavigation.progress(e)=="done")
        let side=WorkoutEntry(raw:["sets":.array([.object(["sides":.object(["L":.object(["done":.bool(true)])])])])])
        #expect(WorkoutNavigation.progress(side)=="partial")
        #expect(WorkoutNavigation.progress(WorkoutEntry(raw:["sets":.array([])]))=="todo")
    }
    @Test func groupsOnlyAdjacentAndNeverCompletesOthers(){
        let entries=["a","a","b","a"].map{WorkoutEntry(raw:["sg":.string($0),"sets":.array([])])}
        #expect(WorkoutNavigation.chips(entries).map(\.entries)==[[0,1],[2],[3]])
        #expect(WorkoutNavigation.chips(entries).allSatisfy{$0.state=="todo"})
    }
    @Test func previousIncludesPartiallyCompletedSide(){
        let set: JSONValue = .object(["done": .bool(false), "sides": .object(["L": .object(["done": .bool(true)]), "R": .object(["done": .bool(false)])])])
        let previous = Workout(raw: ["id": .string("old"), "start": .number(50), "entries": .array([.object(["id": .string("x"), "sets": .array([set])])])])
        let current = Workout(raw: ["id": .string("now"), "start": .number(100)])
        #expect(WorkoutNavigation.previous(exerciseID: "x", before: current, in: [previous])?.id == "old")
    }
    @Test func missingStartDoesNotBecomeEarlierHistory(){
        let entries:JSONValue = .array([.object(["id":.string("ex"),"sets":.array([.object(["done":.bool(true)])])])])
        let current=Workout(raw:["id":.string("now"),"start":.number(100),"entries":entries])
        let unknown=Workout(raw:["id":.string("unknown"),"d":.string("2099-01-01"),"entries":entries])
        let old=Workout(raw:["id":.string("old"),"start":.number(50),"entries":entries])
        #expect(WorkoutNavigation.previous(exerciseID:"ex",before:current,in:[unknown,old])?.id=="old")
        #expect(WorkoutNavigation.previous(exerciseID:"ex",before:current,in:[unknown])==nil)
    }
}
