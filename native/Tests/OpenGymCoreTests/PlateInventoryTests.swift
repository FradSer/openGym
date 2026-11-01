// SPDX-License-Identifier: AGPL-3.0-or-later
import Testing
@testable import OpenGymCore
struct PlateInventoryTests {
    @Test func metadataOnlyIsStandardButZeroCountsMeanNoPlates()throws {
        for value:JSONValue in [.object([:]),.object(["_ts":.number(123)])] {
            let result=try PlateInventory.resolve(value,unit:"kg")
            #expect(!result.isCustom);#expect(result.plates.count==7);#expect(result.plates.allSatisfy{$0.pairs==6})
        }
        let zero=try PlateInventory.resolve(.object(["20":.number(0),"_ts":.number(123)]),unit:"kg")
        #expect(zero.isCustom);#expect(zero.plates.isEmpty)
        #expect(throws:GymError.self){try PlateInventory.resolve(.object(["20":.string("bad")]),unit:"kg")}
        #expect(try PlateInventory.resolve(nil,unit:"lb").plates.count==6)
    }
}
