import SwiftUI
#if os(macOS)
import AppKit
#else
import FileProvider
#endif

/// The few places where macOS and iOS genuinely differ, kept in one file so
/// the rest of the interface is written once.
enum Platform {
    /// Whether a list row has a pointer's double-click as its primary action.
    /// On iOS that action is a single tap, which rows use for selection.
    static var hasDoubleClick: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether a folder in the working copy's tree is selected like a file,
    /// to stage it with the Stage button. Where a tap is all there is, it
    /// folds the folder, and the folder's menu and a swipe stage it.
    static var selectsFolders: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether the click being handled extends a selection to a range, as a
    /// shift-click does with a pointer. A tap on a touch screen never does:
    /// each tap adds or removes one item.
    @MainActor static var isExtendingSelection: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.shift)
        #else
        false
        #endif
    }

    /// How many rows a long list is first built with, the rest being added
    /// once it is on screen; `nil` where a list creates only the rows it
    /// shows. On the Mac a list creates every row it is built with, at about
    /// a millisecond each, and only measures the rows added afterwards. As
    /// many as a tall window shows.
    static var listRowsBuiltFirst: Int? {
        #if os(macOS)
        60
        #else
        nil
        #endif
    }

    /// What happens to untracked files whose changes are discarded, for the
    /// confirmation that asks first. macOS has a Trash to move them to.
    static var untrackedDiscardNote: String {
        #if os(macOS)
        "Untracked files are moved to the Trash."
        #else
        "Untracked files are deleted."
        #endif
    }

    /// Whether the click being handled is an Option-click, which opens a
    /// command's options instead of running it. iOS uses a long press.
    @MainActor static var isOptionClick: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.option)
        #else
        false
        #endif
    }

    /// Whether a clone goes into a folder the user picks. On iOS clones go
    /// into Wye's own location in the Files app, where other apps can open
    /// them (`RepositoryLibrary.newRepositoryFolder`).
    static var clonesIntoChosenFolder: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether a new worktree goes into a folder the user picks, which is
    /// what grants Wye access to it. On iOS worktrees go into Wye's own
    /// location in the Files app, where Wye can write without asking.
    static var placesWorktreesInChosenFolder: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether a submodule or worktree opens in a new tab beside its
    /// repository. On iOS it takes the window's place, as opening any
    /// repository there does.
    static var opensNestedRepositoriesInNewTab: Bool {
        hasWindowTabs
    }

    /// Whether a file can be shown in the system's file browser. macOS has
    /// the Finder; iOS has no public way to open the Files app at a file.
    /// A document picker given the folder to start in is no substitute: for
    /// a repository in Wye's own Files location it opens somewhere else.
    static var canRevealFiles: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Where a placeholder sits to line up with a text editor's first line:
    /// the text view insets its text differently on each platform.
    static var textEditorPlaceholderInsets: EdgeInsets {
        #if os(macOS)
        EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: 0)
        #else
        EdgeInsets(top: 8, leading: 5, bottom: 0, trailing: 0)
        #endif
    }

    /// The space between a text editor and the border drawn round it.
    static var textEditorFieldPadding: EdgeInsets {
        #if os(macOS)
        EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2)
        #else
        EdgeInsets(top: 0, leading: 3, bottom: 0, trailing: 3)
        #endif
    }

    static var revealInFileBrowserTitle: String { "Reveal in Finder" }

    /// Shows a file selected in the Finder.
    @MainActor static func revealInFileBrowser(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }

    /// Whether a file can be opened in the app the system picks for it.
    /// iOS has no such app for a file: its share sheet lists the apps that
    /// open one (`sharesFilesToOpenThem`).
    static var canOpenFilesInOtherApps: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether a file's menu has Share, which is how a file gets to another
    /// app where there is no Open.
    static var sharesFilesToOpenThem: Bool {
        !canOpenFilesInOtherApps
    }

    @MainActor static func openWithDefaultApp(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #endif
    }

    /// An app that can open a file, for an Open With menu.
    struct OpeningApp: Identifiable {
        var url: URL
        var name: String
        var icon: Image?

        var id: URL { url }
    }

    /// The apps that can open a file: the one the system uses for it, then
    /// the others by name, as the Finder lists them. None where there is no
    /// Open (`canOpenFilesInOtherApps`).
    @MainActor static func appsToOpen(_ url: URL) -> (preferred: OpeningApp?, others: [OpeningApp]) {
        #if os(macOS)
        let workspace = NSWorkspace.shared
        let preferredURL = workspace.urlForApplication(toOpen: url)
        func app(_ appURL: URL) -> OpeningApp {
            let name = (try? appURL.resourceValues(forKeys: [.localizedNameKey]))?.localizedName
                ?? appURL.deletingPathExtension().lastPathComponent
            let icon = workspace.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16, height: 16)
            return OpeningApp(url: appURL, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name,
                              icon: Image(nsImage: icon))
        }
        let others = workspace.urlsForApplications(toOpen: url)
            .filter { $0.standardizedFileURL != preferredURL?.standardizedFileURL }
            .map(app)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (preferredURL.map(app), others)
        #else
        return (nil, [])
        #endif
    }

    /// Opens a file in the app given rather than the one the system picks.
    @MainActor static func open(_ url: URL, with app: URL) {
        #if os(macOS)
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        #endif
    }

    /// What removing an untracked file is called: there is a Trash only on macOS.
    static var trashTitle: String {
        #if os(macOS)
        "Move to Trash"
        #else
        "Delete"
        #endif
    }

    /// What happens to an untracked file removed from its menu, for the
    /// confirmation that asks first.
    static var trashNote: String {
        #if os(macOS)
        "It is moved to the Trash, where it can be put back from."
        #else
        "It is deleted and cannot be recovered."
        #endif
    }

    /// The same for several files.
    static var trashNotes: String {
        #if os(macOS)
        "They are moved to the Trash, where they can be put back from."
        #else
        "They are deleted and cannot be recovered."
        #endif
    }

    /// Puts text on the clipboard, which each platform names differently.
    @MainActor static func copyToClipboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    /// Whether the user has asked for less movement on screen, read where
    /// no view's environment is at hand.
    @MainActor static var reducesMotion: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }

    /// The device's name, for the comment of a new SSH key, so that the
    /// key can be told apart on the hosting service. iOS gives only the
    /// model's name to apps.
    @MainActor static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }
}

extension Font {
    /// The font for hashes, diffs and other text that lines up in columns.
    static var code: Font {
        #if os(macOS)
        .system(size: 12, design: .monospaced)
        #else
        .system(.footnote, design: .monospaced)
        #endif
    }

    static var smallCode: Font {
        #if os(macOS)
        .system(size: 11, design: .monospaced)
        #else
        .system(.caption, design: .monospaced)
        #endif
    }
}

extension View {
    /// On the button that discards changes, in the dialog asking whether
    /// to: Command-Delete presses it, as it does a Delete button in the
    /// Mac's own dialogs. Return presses nothing there, so that work is
    /// not thrown away by the key that agrees to everything else.
    func discardsOnCommandDelete() -> some View {
        #if os(macOS)
        // The dialog is an alert of AppKit's, whose button is given the
        // character as it stands and compares it with the key's own: the
        // Delete key sends U+7F. `.delete` is U+8, which menus and
        // SwiftUI's own buttons take for that key and an alert's button
        // never matches.
        keyboardShortcut(KeyEquivalent("\u{7F}"), modifiers: .command)
        #else
        keyboardShortcut(.delete, modifiers: .command)
        #endif
    }

    /// A form in grouped sections, as settings and sheets have. On macOS its
    /// toggles are checkboxes before their titles, as the Mac's own dialogs
    /// have them, rather than the switches at the far end a grouped form
    /// gives them; iOS keeps its switches.
    func groupedFormStyle() -> some View {
        #if os(macOS)
        formStyle(.grouped).toggleStyle(.checkbox)
        #else
        formStyle(.grouped)
        #endif
    }

    /// On iOS, a floating bar at the bottom of the content while there is
    /// something for it to show: a running network operation, or what can
    /// be done with the commits selected in the history's Edit. Fetch, Pull
    /// and Push are in the bar at the top; on macOS all of it is in the
    /// window's toolbar and this adds nothing.
    ///
    /// The bar is a safe area inset rather than a bottom toolbar: a list
    /// then scrolls its last rows clear of it, which it did not do under
    /// the toolbar on iPad.
    @ViewBuilder
    func remoteStatusBar<Bar: View>(isShown: Bool, @ViewBuilder _ bar: () -> Bar) -> some View {
        #if os(macOS)
        self
        #else
        safeAreaInset(edge: .bottom, spacing: 0) {
            if isShown {
                HStack(spacing: 20) { bar() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .imageScale(.large)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    #if os(visionOS)
                    .glassBackgroundEffect(in: .capsule)
                    #else
                    .glassEffect(.regular.interactive(), in: .capsule)
                    #endif
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity)
            }
        }
        #endif
    }

    /// A count on a Pull or Push button in the toolbar: a badge.
    func remoteCount(_ count: Int) -> some View {
        badge(count)
    }

    /// Highlights a row under the iPad's pointer, for rows that are plain
    /// buttons and so get no highlight of their own. The Mac's lists do
    /// without.
    @ViewBuilder
    func pointerHover() -> some View {
        #if os(iOS)
        hoverEffect(.highlight)
        #else
        self
        #endif
    }

    /// Leaves letter case alone, for usernames, tokens and URLs. Only iOS
    /// capitalizes as the user types.
    func noAutocapitalization() -> some View {
        #if os(macOS)
        self
        #else
        textInputAutocapitalization(.never)
        #endif
    }
}

extension URL {
    /// Bookmark data that lets the app reopen a folder the user picked. Only
    /// macOS distinguishes security-scoped bookmarks; on iOS every bookmark to
    /// a picked folder carries its access.
    func repositoryBookmark() throws -> Data {
        #if os(macOS)
        try bookmarkData(options: .withSecurityScope)
        #else
        try bookmarkData()
        #endif
    }

    init(resolvingRepositoryBookmark data: Data, isStale: inout Bool) throws {
        #if os(macOS)
        try self.init(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &isStale)
        #else
        try self.init(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale)
        #endif
    }
}

/// A button that opens the app's settings: the Settings window on macOS, a
/// sheet on iOS, where an app has no settings window of its own.
struct SettingsButton<Label: View>: View {
    /// Whether it is an empty state's button. Said here rather than by a
    /// style around it, which the settings sheet it opens would take on too.
    var inEmptyState = false
    @ViewBuilder var label: Label
    @State private var isPresented = false

    var body: some View {
        #if os(macOS)
        SettingsLink { label }
        #else
        Group {
            if inEmptyState {
                Button { isPresented = true } label: { label }
                    .emptyStateButton()
            } else {
                Button { isPresented = true } label: { label }
            }
        }
        .sheet(isPresented: $isPresented) {
            NavigationStack {
                SettingsView()
                    .navigationTitle("Settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isPresented = false }
                        }
                    }
            }
        }
        #endif
    }
}

extension View {
    /// The look of an empty state's button on iOS: filled and large enough
    /// to tap, where it is otherwise a line of small text. `prominent` is
    /// for the one that is the way forward. A Mac's is a push button as it is.
    @ViewBuilder
    func emptyStateButton(prominent: Bool = false) -> some View {
        #if os(macOS)
        self
        #else
        if prominent {
            buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            buttonStyle(.bordered).controlSize(.large)
        }
        #endif
    }

    /// The smallest a sheet may be. A Mac sheet is as small as its content
    /// unless given a size; an iOS sheet fills the screen or its card, where a
    /// minimum wider than an iPhone would push the content off it.
    func sheetMinimumSize(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        #if os(macOS)
        frame(minWidth: width.map { max($0, 480) }, minHeight: height)
        #else
        self
        #endif
    }
}

// MARK: Window tabs

extension Platform {
    /// Whether windows can be gathered into tabs. Only macOS has window tabs;
    /// on iPad each window is its own scene.
    static var hasWindowTabs: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether a repository can open beside the one on screen instead of in
    /// its place: in a new tab on the Mac, in a window of its own on an
    /// iPad. An iPhone has the one window. `openAsTab` opens it either way.
    @MainActor static var opensRepositoriesBeside: Bool {
        #if os(macOS)
        true
        #else
        UIApplication.shared.supportsMultipleScenes
        #endif
    }

    /// Whether the app has windows besides its repository windows, such as
    /// the activity log; iOS shows those as sheets.
    static var hasAuxiliaryWindows: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Opens a new window with `open` and attaches it to the front window as
    /// a tab. SwiftUI can open a window but has no way to say "as a tab".
    /// Where there are no tabs the window stays one of its own.
    @MainActor
    static func openAsTab(_ open: () -> Void) {
        #if os(macOS)
        let front = NSApp.keyWindow
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        open()
        Task { @MainActor in
            // The new window exists a moment after it is asked for.
            for _ in 0..<20 {
                let fresh = NSApp.windows.first {
                    !existing.contains(ObjectIdentifier($0)) && $0.canBecomeMain && $0.tabbingMode != .disallowed
                }
                if let front, let fresh {
                    if fresh.tabGroup !== front.tabGroup || front.tabGroup == nil {
                        front.addTabbedWindow(fresh, ordered: .above)
                    }
                    fresh.makeKeyAndOrderFront(nil)
                    return
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        #else
        open()
        #endif
    }
}

// MARK: Undo

extension Platform {
    /// Whether the Edit menu's own Undo and Redo give way to Wye's. On macOS
    /// they do, and hand ⌘Z on to a text field that has focus. On iOS the
    /// system's stay, for text, and Wye's follow them without shortcuts,
    /// with an Undo button in the toolbar besides.
    static var replacesUndoMenu: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether the repository window shows Undo and Redo buttons.
    static var showsUndoButtons: Bool {
        !replacesUndoMenu
    }

    static var undoButtonPlacement: ToolbarItemPlacement {
        #if os(macOS)
        .automatic
        #else
        .secondaryAction
        #endif
    }
}

/// The undo state of the text being edited, if any: what the Edit menu
/// offers instead of Wye's own undo while a text field has focus.
@MainActor
@Observable
final class TextEditingUndo {
    static let shared = TextEditingUndo()

    /// Whether a text field or text view has focus.
    private(set) var isEditing = false
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var undoTitle = "Undo"
    private(set) var redoTitle = "Redo"

    private init() {
        #if os(macOS)
        // After every event, as AppKit itself validates its menus.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didUpdateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { TextEditingUndo.shared.update() }
        }
        #endif
    }

    /// Undoes or redoes in the text that has focus.
    func perform(redo: Bool) {
        #if os(macOS)
        NSApp.sendAction(Selector((redo ? "redo:" : "undo:")), to: nil, from: nil)
        #endif
    }

    #if os(macOS)
    private func update() {
        let text = NSApp.keyWindow?.firstResponder as? NSText
        let manager = text?.undoManager
        set(\.isEditing, text != nil)
        set(\.canUndo, manager?.canUndo ?? false)
        set(\.canRedo, manager?.canRedo ?? false)
        set(\.undoTitle, manager?.undoMenuItemTitle ?? "Undo")
        set(\.redoTitle, manager?.redoMenuItemTitle ?? "Redo")
    }

    /// Assigns only real changes, so the menu is not rebuilt after every event.
    private func set<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<TextEditingUndo, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }
    #endif
}

// MARK: History

extension Platform {
    /// Whether the history offers compact and regular rows. iOS chooses by
    /// the width it has.
    static var choosesHistoryRowSize: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Whether choosing several rows takes an edit mode, as on iOS, rather
    /// than Shift- and Command-clicks.
    static var selectsSeveralInEditMode: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }
}

/// Turns on choosing several rows, where that takes an edit mode.
struct SelectionModeButton: View {
    var body: some View {
        #if os(macOS)
        EmptyView()
        #else
        EditButton()
        #endif
    }
}

extension View {
    /// Keeps `isOn` with the edit mode that `SelectionModeButton` turns on
    /// and off, so that what else is on screen can follow it. The mode is
    /// otherwise the list's and the button's own, which nothing beside
    /// them can read.
    func selectionMode(_ isOn: Binding<Bool>) -> some View {
        #if os(macOS)
        self
        #else
        environment(\.editMode, Binding {
            isOn.wrappedValue ? .active : .inactive
        } set: { mode in
            isOn.wrappedValue = mode.isEditing
        })
        #endif
    }
}

// MARK: Home folder

extension Platform {
    /// The user's own home folder. Inside the sandbox `URL.homeDirectory` is
    /// the app's container, so on macOS the real one is looked up from the
    /// account. The app cannot read it; a file dialog can start there.
    static var userHomeDirectory: URL {
        #if os(macOS)
        if let entry = getpwuid(getuid()), let path = entry.pointee.pw_dir {
            return URL(filePath: String(cString: path), directoryHint: .isDirectory)
        }
        #endif
        return .homeDirectory
    }
}

// MARK: Showing the settings

extension View {
    /// Shows the settings when something asks ``SettingsFocus`` for them:
    /// the Settings window on macOS, a sheet on iOS.
    func settingsOpener() -> some View {
        modifier(SettingsOpener())
    }
}

private struct SettingsOpener: ViewModifier {
    @State private var focus = SettingsFocus.shared
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content.onChange(of: focus.requests) { openSettings() }
        #else
        content.sheet(isPresented: $focus.isPresented) {
            NavigationStack {
                SettingsView()
                    .navigationTitle("Settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { focus.isPresented = false }
                        }
                    }
            }
        }
        #endif
    }
}

// MARK: Code text

extension Platform {
    /// The point size code is drawn at until the reader picks another: the
    /// size of `Font.code` on each platform.
    static var defaultCodeFontSize: Double {
        #if os(macOS)
        12
        #else
        13
        #endif
    }

    /// Whether a diff or file shows a Find button. On macOS Find is in the
    /// Edit menu with its shortcut; on iOS a button is the way to reach it.
    static var showsFindButton: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }
}

// MARK: Files location

extension Platform {
    /// Whether Wye's repositories have a location of their own in the
    /// system's file browser, through the File Provider extension. Only iOS
    /// has one: on macOS repositories are wherever the user keeps them, and
    /// the Finder shows them there.
    static var hasFilesLocation: Bool {
        // visionOS has no Files extension: clones go in Documents there.
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// Asks the Files app to list these folders of the location again, by
    /// their identifiers (`nil` for the top level).
    static func signalFilesLocation(_ identifiers: [String?]) {
        #if os(iOS)
        for identifier in identifiers {
            let item = identifier.map(NSFileProviderItemIdentifier.init(rawValue:)) ?? .rootContainer
            NSFileProviderManager.default.signalEnumerator(for: item) { _ in
                // Nothing to do when no one is looking at the folder.
            }
        }
        #endif
    }
}

#if os(visionOS)
// MARK: visionOS

extension View {
    /// visionOS has no navigation subtitle; the title stands alone there.
    func navigationSubtitle<S: StringProtocol>(_ subtitle: S) -> some View {
        self
    }
}
#endif

/// Runs `body` animated, unless the user has asked for reduced motion:
/// then the change simply happens.
@MainActor
func withMotion<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Platform.reducesMotion ? nil : animation, body)
}
