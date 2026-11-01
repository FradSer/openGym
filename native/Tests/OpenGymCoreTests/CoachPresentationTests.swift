// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore
struct CoachPresentationTests {
 @Test func reviewRetainsUnknownAndDraftNeverApplies() throws {
  let p=try CoachPresentation.decode(Data(#"{"id":"p","kind":"review","future":{"keep":true},"changes":[{"id":"c","type":"sets","before":3,"after":4},{"id":"u","type":"future"}]}"#.utf8))
  #expect(p.changes.count == 2);#expect(!p.changes[1].selectable)
  #expect(p.raw["future"]?.object?["keep"] == .bool(true))
  let draft=try p.decisionDraft(selected:["c"],dismissed:false)
  #expect(draft.object?["applied"] == .bool(false));#expect(draft.object?["state"] == .string("reviewed-not-applied"))
  #expect(throws:GymError.self){try p.decisionDraft(selected:["u"],dismissed:false)}
 }
 @Test func duplicateAndMalformedResultsRefused() {
  for json in [#"{"kind":"review"}"#,#"{"kind":"review","changes":[{"id":"a","type":"sets"},{"id":"a","type":"reps"}]}"#,#"{"kind":"debrief","score":11}"#,#"{"kind":"debrief","highlights":[42]}"#,#"{"kind":"create","bundle":{"routines":[{"ex":[]}]}}"#] {
   #expect(throws:(any Error).self){try CoachPresentation.decode(Data(json.utf8))}
  }
 }
 @Test func statusEnvelopeAndHistoricalDecisions() throws {
  let p=try CoachPresentation.decode(Data(#"{"pending":{"kind":"review","decisions":[{"type":"sets","status":"accepted","after":4}]}}"#.utf8))
  #expect(p.changes.first?.status == "accepted")
  let d=try CoachPresentation.decode(Data(#"{"kind":"debrief","score":8,"highlights":["真实返回"],"nextTime":["休息"]}"#.utf8))
  #expect(d.score == 8);#expect(d.lines("nextTime") == ["休息"])
 }
 @Test func disabledServerIsUnavailableNotMalformed() throws {
  let c=try CoachCohortPresentation(.object(["ok":.bool(false),"enabled":.bool(false)]))
  #expect(!c.enabled);#expect(!c.ready);#expect(c.sessions == nil)
 }
 @Test func contradictoryCohortThresholdNeverLeaks() throws {
  let c=try CoachCohortPresentation(.object(["sharing":.bool(true),"ok":.bool(true),"people":.number(2),"minPeople":.number(10),"sessionsPerWeek":.object(["median":.number(4)])]))
  #expect(!c.ready);#expect(c.sessions == nil)
 }
 @Test func privacyThresholdHidesStatistics() throws {
  for value:JSONValue in [.object(["sharing":.bool(false),"ok":.bool(true),"sessionsPerWeek":.object(["median":.number(4)])]),.object(["sharing":.bool(true),"ok":.bool(false),"exercises":.array([.object(["id":.string("1")])])])] {
   let c=try CoachCohortPresentation(value);#expect(c.sessions == nil);#expect(c.exercises.isEmpty)
  }
 }
}

extension CoachPresentationTests {
 @Test func refineAndSpecificDebriefMatchUpstreamProtocol() throws {
  let refine=try CoachRequestPresentation.payload(action:"refine",text:"每次短一点",profile:nil,workoutID:nil)
  #expect(refine.path == "/api/coach/plan");#expect(refine.body["refine"] == .string("每次短一点"));#expect(refine.body["intake"] == nil)
  let debrief=try CoachRequestPresentation.payload(action:"debrief",text:"",profile:nil,workoutID:"history-id")
  #expect(debrief.body["workoutId"] == .string("history-id"))
  #expect(try CoachRequestPresentation.payload(action:"debrief",text:"",profile:nil,workoutID:"").body["workoutId"] == .null)
  #expect(throws:GymError.self){try CoachRequestPresentation.payload(action:"refine",text:"  ",profile:nil,workoutID:nil)}
 }
 @Test func actualJobOutcomeHasNoInventedSuccess() {
  #expect(CoachRequestPresentation.outcome(.object([:])) == nil)
  #expect(CoachRequestPresentation.outcome(.object(["outcome":.string("failed"),"errorClass":.string("noworkout")])) == "任务失败 · 错误：noworkout")
  #expect(CoachRequestPresentation.outcome(.object(["outcome":.string("nochange")])) == "没有需要修改的内容")
 }
}
