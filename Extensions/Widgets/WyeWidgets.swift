import SwiftUI
import WidgetKit
import WyeShared

@main
struct WyeWidgets: WidgetBundle {
    var body: some Widget {
        UnpushedChangesWidget()
        RepositoryWidget()
        #if !os(visionOS)
        // visionOS has no controls.
        FetchAllControl()
        #endif
    }
}
