import Foundation
import OpenGymCore
@main struct VerifyHomeSchedule {
 static func main() throws {
  let date = Date(timeIntervalSince1970:1793404800)
  let today = homeDay(date)
  let weekday = String(Calendar(identifier:.gregorian).component(.weekday,from:date)-1)
  let tomorrow = Calendar.current.date(byAdding:.day,value:1,to:date)!
  var raw:[String:JSONValue] = ["workouts":.array([]),"routines":.array(["a","b","c"].map { .object(["id":.string($0),"name":.string($0)]) }),"week":.object([weekday:.array([.string("a"),.string("c")])]),"queue":.object(["ids":.array([.string("a"),.string("b")]),"since":.number(1000),"startsOn":.string(today),"strict":.bool(true)])]
  raw["workouts"] = .array([.object(["id":.string("w"),"name":.string("a"),"d":.string(today),"start":.number(2000),"routineIds":.array([.string("a")]),"entries":.array([])])])
  var backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.done("a",backup,today:today))
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["b","c"])
  raw["dayPlan"] = .object([homeDay(tomorrow):.string("b")]);backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["c"])
  precondition(HomeSchedule.effective(backup,date:tomorrow,today:date) == ["b"])
  raw["dayPlan"] = .object([today:.string("rest")]);backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date).isEmpty)
  raw["dayPlan"] = .object([today:.string("c")]);backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["c"])
  raw["queue"] = .object(["ids":.array([.string("a")]),"strict":.bool(true)]);backup = try OpenGymBackup(raw:raw)
  precondition(!HomeSchedule.done("a",backup,today:today))
  // A pin on a done session is fulfilled: the day reads as if it had not been pinned.
  raw["queue"] = .object(["ids":.array([.string("a"),.string("b")]),"since":.number(1000),"startsOn":.string(today)])
  raw["dayPlan"] = .object([today:.string("a")]);backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["b","c"])
  // A routine of the loop this app runs has no weekday of its own, whichever segment is running.
  raw["rotation"] = .object(["id":.string("r1"),"sequence":.array([.string("a"),.string("rest"),.string("b")])])
  raw["queue"] = .object(["ids":.array([.string("a")]),"since":.number(1000),"startsOn":.string(today),"rotationId":.string("r1")])
  raw["workouts"] = .array([]);raw["dayPlan"] = .object([:]);raw["week"] = .object([weekday:.array([.string("b"),.string("c")])])
  backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["a","c"])
  // A date given several routines is the day: both train, the weekday's own do not ride along.
  raw["rotation"] = .null
  raw["queue"] = .object(["ids":.array([.string("a"),.string("b")]),"since":.number(1000),"startsOn":.string(today)])
  raw["week"] = .object([weekday:.array([.string("c")])])
  raw["dayPlan"] = .object([today:.string("b")]);raw["dayPlanIds"] = .object([today:.array([.string("b"),.string("c")])])
  backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["b","c"])
  // A finished session moves the day on: with push done, pull is what the home day names.
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let repo = try WorkoutRepository(fileURL: directory.appendingPathComponent("state.json"))
  try repo.setValue(key: "routines", value: .array(["push","pull"].map { id in
      .object(["id":.string(id),"name":.string(id),"ex":.array([.object(["id":.string("0025"),"sets":.number(1),"reps":.number(8),"weight":.number(20)])])]) }))
  try repo.setValue(key: "queue", value: .object(["ids":.array([.string("push"),.string("pull")]),"since":.number(1000),"startsOn":.string(today)]))
  let started = date.addingTimeInterval(60)
  try repo.startRoutine(id: "push", now: started)
  try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: started.addingTimeInterval(10))
  try repo.finishRecordedWorkout(now: started.addingTimeInterval(20))
  precondition(HomeSchedule.effective(repo.state.backup,date:date,today:date) == ["pull"])
  print("PASS: 11 actual-source HomeSchedule assertions (done, queue+weekday, future pin, pin date, rest, override, fulfilled pin, loop weekday, combined pick, finish moves the day on)")
 }
}
