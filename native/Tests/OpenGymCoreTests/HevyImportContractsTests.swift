// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Testing
@testable import OpenGymCore
struct HevyImportContractsTests {
 @Test func hostAndMethodPinnedSecretNeverInURL() throws {
  let r=try HevyImportContract.request(resource:.workouts,page:2,key:"fixture")
  #expect(r.url?.absoluteString == "https://api.hevyapp.com/v1/workouts?page=2&pageSize=10")
  #expect(r.httpMethod == "GET");#expect(r.value(forHTTPHeaderField:"api-key") == "fixture")
  #expect(throws:GymError.self){try HevyImportContract.request(resource:.body,page:1,key:"a\nInjected: x")}
 }
 @Test func completeOnlyAfterAllPages() throws {
  var c=HevyPageCollection(resource:.workouts)
  try c.append(HevyImportContract.decode(data:Data(#"{"page":1,"page_count":2,"workouts":[{"id":"w","unknown":true}]}"#.utf8),status:200,resource:.workouts,page:1))
  #expect(!c.complete);#expect(c.items[0].object?["unknown"] == .bool(true))
  try c.append(HevyImportContract.decode(data:Data(#"{"page":2,"page_count":2,"workouts":[]}"#.utf8),status:200,resource:.workouts,page:2))
  #expect(c.complete)
 }
 @Test func malformedEarlyEmptyAndFailuresDoNotCount() {
  for json in [#"{"page_count":2,"workouts":[]}"#,#"{"page_count":1,"workouts":[4]}"#,#"{"workouts":[]}"#] {
   #expect(throws:(any Error).self){try HevyImportContract.decode(data:Data(json.utf8),status:200,resource:.workouts,page:1)}
  }
  #expect(throws:GymError.self){try HevyImportContract.decode(data:Data(),status:429,resource:.workouts,page:1)}
 }
 @Test func changedPaginationIsExplicitFailure() throws {
  var c=HevyPageCollection(resource:.routines)
  try c.append(HevyImportContract.decode(data:Data(#"{"page_count":2,"routines":[{}]}"#.utf8),status:200,resource:.routines,page:1))
  #expect(throws:GymError.self){try c.append(HevyImportContract.decode(data:Data(#"{"page_count":3,"routines":[{}]}"#.utf8),status:200,resource:.routines,page:2))}
  #expect(c.completedPages == 1);#expect(!c.complete)
 }
}
extension HevyImportContractsTests {
 @Test func pinnedIdentityMapDoesNotGuessTitles() {
  #expect(HevyImportContract.catalogueIDs.count == 297)
  #expect(HevyImportContract.catalogueIDs["018ADC12"] == "3017")
  #expect(HevyImportContract.catalogueIDs["Bench press"] == nil)
 }
}

extension HevyImportContractsTests {
 @Test func emptyZeroPageAccountIsCompleteOnlyWhenEmpty() throws {
  var c=HevyPageCollection(resource:.body)
  try c.append(HevyImportContract.decode(data:Data(#"{"page_count":0,"body_measurements":[]}"#.utf8),status:200,resource:.body,page:1))
  #expect(c.complete);#expect(c.items.isEmpty)
  #expect(throws:GymError.self){try HevyImportContract.decode(data:Data(#"{"page_count":0,"body_measurements":[{}]}"#.utf8),status:200,resource:.body,page:1)}
 }
}
