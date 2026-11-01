// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import OpenGymCore
@main struct VerifyHomeVisual {
 static func main() {
  let noon=HomeVisualData.day("2026-10-20")!
  precondition(HomeVisualData.day("2026-02-30")==nil)
  precondition(HomeVisualData.day("2026-2-01")==nil)
  let rows:[JSONValue] = [
   .object(["d":.string("2026-10-20"),"w":.number(100),"t":.number(noon.addingTimeInterval(3600).timeIntervalSince1970*1000)]),
   .object(["d":.string("2026-10-21"),"w":.number(220.46226218),"unit":.string("lb"),"t":.number(noon.timeIntervalSince1970*1000)]),
   .object(["d":.string("2026-10-22"),"w":.number(60),"unit":.string("stone")]),
   .object(["d":.string("2026-10-23"),"w":.number(-2)]),
   .object(["d":.string("invalid"),"w":.number(80)]),
   .object(["d":.string("2026-10-24"),"w":.number(80),"unit":.number(1)])
  ]
  let values=HomeVisualData.weights(rows,unit:"kg")
  precondition(values.points.count==2 && values.skipped==4)
  precondition(abs(values.points[1].weight-100)<0.0001)
  precondition(values.points[0].date==noon.addingTimeInterval(3600))
  precondition(values.points[1].date==HomeVisualData.day("2026-10-21")!)
  precondition(HomeVisualData.weights(rows,unit:"unknown").points.isEmpty)
  print("PASS: 8 HomeVisualData date, mixed-unit and invalid-data assertions")
 }
}
