import Foundation
import OpenGymCore
@main struct VerifyPlanTransfer {
 static func main() throws {
  let raw = Data(#"{"opengym_plan":1,"unit":"kg","name":"test","routines":[{"id":"r","name":"Push","ex":[{"id":"0025","sets":3,"reps":8,"weight":60}]}],"week":{"1":["r"]},"customEx":[]}"#.utf8)
  let bundle = try NativePlanTransfer.parse(raw,destinationUnit:"lb")
  precondition(bundle.routines[0]["ex"]?.array?[0].object?["weight"]?.number == 132.5)
  var backup = OpenGymBackup(); backup.raw["unit"] = .string("lb")
  backup.raw["routines"] = .array([.object(["id":.string("r"),"name":.string("Old"),"ex":.array([])])])
  backup.raw["week"] = .object(["2":.array([.string("r")])])
  let fields = try NativePlanTransfer.merged(bundle,backup:backup,selected:["r"],applySchedule:true)
  let routines = NativePlanTransfer.objects(fields["routines"])
  precondition(routines.count == 2 && routines[0]["name"]?.string == "Old" && routines[1]["id"]?.string != "r")
  precondition(fields["week"]?.object?["2"] == nil)
  precondition(fields["week"]?.object?["1"]?.array?.first?.string == routines[1]["id"]?.string)
  for (key,value) in fields { backup.raw[key] = value }
  let roundTrip = try NativePlanTransfer.parse(NativePlanTransfer.export(backup),destinationUnit:"lb")
  precondition(roundTrip.routines.count == 2)
  for key in ["ppl","upper-lower","full-body","5x5"] {
   let starter = try NativePlanTransfer.starter(key,unit:"lb")
   precondition(!starter.routines.isEmpty && starter.week.count >= 3)
  }
  let fitted = try NativePlanTransfer.starter("ppl",unit:"kg",equipment:["dumbbell","bench","body weight"])
  precondition(!fitted.routines.isEmpty)
  // Differential fixture observed by running pinned upstream buildStarterPlan with identical equipment.
  let expectedFitted = [
   ["0289","0314","0426","0334","0373","0251"],
   ["4425","0293","2327","0294","0313"],
   ["0291","1459","0411","0882","6161","1178"]
  ]
  precondition(fitted.routines.map { NativePlanTransfer.objects($0["ex"]).map(NativePlanTransfer.id) } == expectedFitted)
  for routine in fitted.routines {
   for entry in NativePlanTransfer.objects(routine["ex"]) {
    let id = NativePlanTransfer.id(entry)
    precondition(NativeEquipmentFilter.available(ExerciseCatalogue.index[id]!,equipment:["dumbbell","bench","body weight"]))
   }
  }
  let starter = try NativePlanTransfer.starter("ppl",unit:"lb")
  let first = try NativePlanTransfer.merged(starter,backup:backup,selected:Set(starter.routines.map(NativePlanTransfer.id)),applySchedule:true)
  for (key,value) in first { backup.raw[key] = value }
  let second = try NativePlanTransfer.merged(starter,backup:backup,selected:Set(starter.routines.map(NativePlanTransfer.id)),applySchedule:true)
  precondition(NativePlanTransfer.objects(first["routines"]).count == NativePlanTransfer.objects(second["routines"]).count)
  let ids = NativePlanTransfer.objects(backup.raw["routines"]).map(NativePlanTransfer.id)
  backup.raw["rotation"] = .object(["id":.string("rotation"),"sequence":.array([.string(ids[0]),.string("rest"),.string(ids[1])]),"label":.string("test")])
  let queueFields = try NativePlanTransfer.startNewPass(backup,now:Date(timeIntervalSince1970:1800000000))
  for (key,value) in queueFields { backup.raw[key] = value }
  precondition(NativePlanTransfer.queueIDs(backup) == [ids[0]])
  precondition(NativePlanTransfer.queueDone(backup).isEmpty)
  backup.raw["workouts"] = .array([.object(["id":.string("w"),"start":.number(1800000001000),"routineIds":.array([.string(ids[0])]),"entries":.array([])])])
  precondition(NativePlanTransfer.queueDone(backup) == [ids[0]])
  var rejected = false
  do { _ = try NativePlanTransfer.parse(Data(#"{"opengym_plan":1,"routines":[{"id":"r","ex":[{"id":"missing"}]}]}"#.utf8),destinationUnit:"kg") } catch { rejected = true }
  precondition(rejected)
  let noDumbbells = try OpenGymBackup(raw:["workouts":.array([]),"dumbbells":.object(["none":.object(["on":.bool(true)])])])
  precondition(!NativeEquipmentFilter.available(["id":.string("x"),"eq":.string("dumbbell")],backup:noDumbbells))
  let detailed = try NativePlanTransfer.parse(Data(#"{"opengym_plan":1,"unit":"kg","routines":[{"id":"r","ex":[{"id":"0025","weight":10,"warmup":[{"weight":20}],"subs":["c1"]}]}],"customEx":[{"id":"c1","n":"Custom","bp":"chest"}]}"#.utf8),destinationUnit:"lb")
  precondition(detailed.routines[0]["ex"]?.array?[0].object?["warmup"]?.array?[0].object?["weight"]?.number == 44)
  let detailedFields = try NativePlanTransfer.merged(detailed,backup:backup,selected:["r"],applySchedule:false)
  let newCustomID = NativePlanTransfer.objects(detailedFields["customEx"]).last?["id"]?.string
  let newSubs = NativePlanTransfer.objects(detailedFields["routines"]).last?["ex"]?.array?[0].object?["subs"]?.array?[0].string
  precondition(newCustomID == newSubs && newCustomID != "c1")
  for bad in [
    #"{"opengym_plan":1,"routines":[],"customEx":[42]}"#,
    #"{"opengym_plan":1,"routines":[{"id":"r","ex":[{"id":"0025","subs":["missing"]}]}]}"#
  ] {
    var didReject = false
    do { _ = try NativePlanTransfer.parse(Data(bad.utf8),destinationUnit:"kg") } catch { didReject = true }
    precondition(didReject)
  }
  print("Plan transfer verified: upstream v1 conversion, additive fresh IDs, schedule replacement, export round-trip, four real starter templates, repeat reuse, segmented queue start/done, bad ID refusal, equipment exclusion.")
 }
}
