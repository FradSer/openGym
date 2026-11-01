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
  precondition(HomeSchedule.done("a",backup))
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["b","c"])
  raw["dayPlan"] = .object([homeDay(tomorrow):.string("b")]);backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["c"])
  precondition(HomeSchedule.effective(backup,date:tomorrow,today:date) == ["b"])
  raw["dayPlan"] = .object([today:.string("rest")]);backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date).isEmpty)
  raw["dayPlan"] = .object([today:.string("c")]);backup = try OpenGymBackup(raw:raw)
  precondition(HomeSchedule.effective(backup,date:date,today:date) == ["c"])
  raw["queue"] = .object(["ids":.array([.string("a")]),"strict":.bool(true)]);backup = try OpenGymBackup(raw:raw)
  precondition(!HomeSchedule.done("a",backup))
  print("PASS: 7 actual-source HomeSchedule assertions (done, queue+weekday, future pin, pin date, rest, override)")
 }
}
