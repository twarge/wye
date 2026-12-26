import AppIntents
import SwiftUI
import WyeShared
import WyeUI

@main
struct WyeApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: ServicesDelegate
    #endif

    init() {
        IntentsSupport.start { WyeShortcuts.updateAppShortcutParameters() }
    }

    var body: some Scene {
        WyeScene()
    }
}

/// Names WyeShared's intents for the app's own metadata, which is where
/// Siri, Shortcuts and Spotlight look for them. The app reaches WyeShared
/// only through WyeUI, and Xcode does not call this entry redundant, as it
/// does one for a library the target links itself. WyeUI is such a library:
/// its intents and App Shortcuts are in the metadata with no entry.
struct WyeAppIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [WyeSharedIntentsPackage.self]
    }
}
