// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
public enum OnboardingPolicy {
    public static func shouldPresent(_ backup: OpenGymBackup) -> Bool {
        backup.raw["nativeOnboardingComplete"]?.bool != true
    }
    public static func completionFields(mode: String) throws -> [String: JSONValue] {
        guard ["local","import","server"].contains(mode) else { throw GymError.invalidInput(GymLocalization.string("入门模式无效")) }
        return ["nativeOnboardingComplete":.bool(true),"nativePreferredMode":.string(mode)]
    }
}
