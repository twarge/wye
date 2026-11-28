import Foundation
import Testing
@testable import WyeUI

/// Whether submodules follow a checkout, pull or the like without asking.
@MainActor
@Suite struct SubmodulePreferenceTests {
    private func freshDefaults() -> UserDefaults {
        let name = "WyeUITests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func itIsOnOnAFreshInstall() {
        #expect(SubmodulePreferences.updatesAutomatically(defaults: freshDefaults()))
    }

    /// What the switch in Settings saves.
    @Test func turningItOffAndOnIsRemembered() {
        let defaults = freshDefaults()
        defaults.set(SubmodulePreferences.off, forKey: SubmodulePreferences.autoUpdateKey)
        #expect(!SubmodulePreferences.updatesAutomatically(defaults: defaults))
        defaults.set(SubmodulePreferences.always, forKey: SubmodulePreferences.autoUpdateKey)
        #expect(SubmodulePreferences.updatesAutomatically(defaults: defaults))
    }

    /// The setting was once Never, Ask or Always, saved under the same key.
    /// Never still holds, and Ask, which is gone, reads as on.
    @Test func aChoiceMadeWhenItCouldAskStillHolds() {
        let defaults = freshDefaults()
        for (saved, updates) in [("off", false), ("ask", true), ("always", true)] {
            defaults.set(saved, forKey: SubmodulePreferences.autoUpdateKey)
            #expect(SubmodulePreferences.updatesAutomatically(defaults: defaults) == updates, "\(saved)")
        }
    }
}
