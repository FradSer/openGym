import Testing
@testable import OpenGymCore
struct OnboardingTests {
    @Test func firstRunIsExplicitAndDoesNotRequirePermissions() throws {
        var backup=OpenGymBackup()
        #expect(OnboardingPolicy.shouldPresent(backup))
        backup.raw.merge(try OnboardingPolicy.completionFields(mode:"local")){_,new in new}
        #expect(!OnboardingPolicy.shouldPresent(backup))
        #expect(backup.raw["health"] == nil)
        #expect(backup.raw["nativePreferredMode"]?.string=="local")
        #expect(throws:GymError.self){try OnboardingPolicy.completionFields(mode:"auto-upload")}
    }
}
