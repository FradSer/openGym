// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
extension WorkoutRepository {
    func sessionBodyweight(_ weight:Double?) throws -> JSONValue {
        guard let weight else{return .null}
        guard weight.isFinite,weight>0,weight<=10_000 else{throw GymError.invalidInput(GymLocalization.string("体重须为有效正数且不超过10000"))}
        return .number(weight)
    }
}
