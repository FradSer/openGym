// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import OpenGymCore
@main struct VerifyNativeReport {
 static func main() {
  let today=HomeVisualData.day("2026-10-31")!
  let week=NativeReportData.range("7d",from:today,to:today,today:today)
  precondition(week.contains(HomeVisualData.day("2026-10-25")!) && !week.contains(HomeVisualData.day("2026-10-24")!))
  let custom=NativeReportData.range("custom",from:HomeVisualData.day("2026-11-20")!,to:HomeVisualData.day("2026-10-29")!,today:today)
  precondition(custom.to==Calendar.current.startOfDay(for:today) && custom.contains(HomeVisualData.day("2026-10-29")!))
  let work=WorkoutSet(raw:["done":.bool(true),"r":.number(8)])
  let warm=WorkoutSet(raw:["done":.bool(true),"phase":.string("warmup")])
  let sides=WorkoutSet(raw:["sides":.object(["L":.object(["done":.bool(true)]),"R":.object(["done":.bool(true)])])])
  precondition(NativeReportData.completedUnits(work)==1 && NativeReportData.completedUnits(warm)==0 && NativeReportData.completedUnits(sides)==2)
  let bad=Workout(raw:["id":.string("bad"),"d":.string("2026-02-30"),"entries":.array([])])
  let good=Workout(raw:["id":.string("good"),"d":.string("2026-10-30"),"start":.number(1000),"end":.number(61000),"entries":.array([.object(["id":.string("001"),"sets":.array([.object(work.raw),.object(warm.raw),.object(sides.raw)])])])])
  let sessions=NativeReportData.sessions([bad,good],in:week)
  precondition(sessions.count==1 && sessions[0].sets==3 && sessions[0].minutes==1)
  let safe=NativeReportData.safeSetFields(["note":.string("private"),"w":.number(50),"sides":.object(["L":.object(["note":.string("private"),"r":.number(5)]),"secret":.object(["note":.string("private")])])])
  precondition(safe["note"]==nil && safe["w"]?.number==50 && safe["sides"]?.object?["L"]?.object?["note"]==nil && safe["sides"]?.object?["secret"]==nil)
  print("PASS: 5 actual-source report range/count/time/privacy assertions")
 }
}
