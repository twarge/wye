import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Launch arguments that put Wye in a known state for screenshots, as
/// `scripts/screenshots.sh` takes them. With none of them nothing changes.
///
///     -ScreenshotMode YES               no setup sheet and no tips
///     -ScreenshotAuthor "Ada Pine <ada@example.com>"   who commits are by
///     -ScreenshotRepository orchard     opens the listed repository of that name
///     -ScreenshotView history           history | workingCopy, as the window opens
///     -ScreenshotFile README.md         the working copy file to show
///     -ScreenshotWindow 1240x780        (macOS) the window's size, in points
///     -ScreenshotAppearance dark        (macOS) light | dark, whatever the system's
///
/// Each is a launch argument, so it lasts for that run only and is never
/// saved: the argument domain sits above the app's own settings.
enum ScreenshotMode {
    private static var defaults: UserDefaults { .standard }

    static var isOn: Bool { defaults.bool(forKey: "ScreenshotMode") }

    /// The repository to open in the first window, by its name in the list.
    static var repository: String? { isOn ? defaults.string(forKey: "ScreenshotRepository") : nil }

    /// How a repository opens for the screenshot: the view, with the checked
    /// out commit selected in the history.
    static func savedWindow(for bookmark: RepositoryBookmark) -> SavedWindow? {
        guard isOn else { return nil }
        let selection: SidebarItem = switch defaults.string(forKey: "ScreenshotView") {
        case "workingCopy": .workingCopy
        default: .history
        }
        return SavedWindow(
            repository: bookmark.id, selection: selection, commit: nil,
            commitIsHead: selection == .history ? true : nil,
            workingCopyFile: defaults.string(forKey: "ScreenshotFile")
        )
    }

    /// Called once, as the app starts.
    @MainActor
    static func start() {
        guard isOn else { return }
        // Who commits are by, so the commit box is ready rather than asking.
        // Saved, in the screenshot run's own container or simulator.
        if let author = defaults.string(forKey: "ScreenshotAuthor"),
           AuthorProfiles.shared.defaultProfile?.isComplete != true {
            let parts = author.split(separator: "<", maxSplits: 1)
            let name = parts.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? author
            let email = parts.count > 1 ? parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "> ")) : ""
            try? AuthorProfiles.shared.save(AuthorProfile(name: name, email: email))
        }
        #if os(macOS)
        switch defaults.string(forKey: "ScreenshotAppearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        #endif
    }

    #if os(macOS)
    /// The window size the screenshot wants, from `-ScreenshotWindow WxH`.
    static var windowSize: CGSize? {
        guard isOn, let text = defaults.string(forKey: "ScreenshotWindow") else { return nil }
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
    #endif
}

extension View {
    /// Sizes and places the window for a screenshot, and brings the app to
    /// the front so the window draws as the active one. Nothing otherwise.
    @ViewBuilder
    func screenshotWindow() -> some View {
        #if os(macOS)
        if let size = ScreenshotMode.windowSize {
            background(ScreenshotWindowSizer(size: size))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct ScreenshotWindowSizer: NSViewRepresentable {
    let size: CGSize

    func makeNSView(context: Context) -> NSView { SizingView(size: size) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class SizingView: NSView {
        let size: CGSize

        init(size: CGSize) {
            self.size = size
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // After SwiftUI has given the window its own size.
            DispatchQueue.main.async { [size] in
                let visible = window.screen?.visibleFrame ?? .zero
                window.isRestorable = false
                window.setFrame(
                    NSRect(x: visible.minX + 40, y: visible.maxY - size.height - 40,
                           width: size.width, height: size.height),
                    display: true
                )
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}
#endif
