import Foundation
import OpenGymCore
@main struct VerifyCatalogue {
 static func main() throws {
  precondition(ExerciseCatalogue.all.count == 5632)
  precondition(Set(ExerciseCatalogue.all.compactMap {$0["id"]?.string}).count == 5632)
  precondition(ExerciseCatalogue.all.allSatisfy {$0["img"] == nil && $0["gif"] == nil})
  precondition(ExerciseCatalogue.name("0025", backup:nil) == "barbell bench press")
  var backup = OpenGymBackup()
  backup.raw["customEx"] = .array([.object(["id":.string("0025"),"n":.string("Custom override")])])
  precondition(ExerciseCatalogue.exercises(backup:backup).count == 5632)
  precondition(ExerciseCatalogue.name("0025", backup:backup) == "Custom override")
  print("Catalogue verified: 5632 unique records, no media, ID name lookup and custom override pass.")
 }
}
