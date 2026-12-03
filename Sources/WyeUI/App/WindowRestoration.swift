import Foundation
import GitKit

/// The lists of a repository window whose scroll positions are kept.
enum RememberedList: String, Codable, CodingKeyRepresentable, Hashable, Sendable {
    case sidebar, history, workingCopy, reflog
}

/// What a repository window shows, kept so that it opens the same way
/// again: the repository, what the sidebar selects, the commit selected in
/// the history, the file selected in the working copy, and where each of
/// its lists is scrolled to.
struct SavedWindow: Codable, Hashable {
    var repository: UUID
    var selection: SidebarItem?
    /// The commit's full hash.
    var commit: String?
    /// Whether that commit was the checked-out one. Then the window
    /// reopens on whatever is checked out by then, as a window opened
    /// afresh does, not on where the branch used to be. Added later than
    /// the rest, as those below were: older saved windows have none.
    var commitIsHead: Bool?
    /// The file shown in the working copy, by its path.
    var workingCopyFile: String?
    /// Where each list is scrolled to; none for a list at its top.
    var scroll: [RememberedList: ScrollMark]?

    /// As scene storage keeps it.
    var encoded: String? {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// The selected commit, if its hash still reads as one.
    var commitID: OID? {
        commit.flatMap(OID.init(hex:))
    }
}

extension SavedWindow {
    init?(encoded: String?) {
        guard let data = encoded?.data(using: .utf8),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = saved
    }

    @MainActor
    init(_ model: RepositoryModel) {
        // One still waiting for its history to load is kept as it was.
        let selected = model.history.selection
        let isHead = selected.map { $0 == model.snapshot?.head.target } ?? model.restoresHead
        // Read for whoever watches this to see the lists note their places.
        _ = model.viewMemory.revision
        let scroll = model.viewMemory.marks.filter { !$0.value.isAtTop }
        self.init(
            repository: model.id, selection: model.selection,
            commit: (selected ?? model.commitToRestore)?.hex,
            commitIsHead: isHead ? true : nil,
            workingCopyFile: model.workingCopy.selection,
            scroll: scroll.isEmpty ? nil : scroll
        )
    }
}

/// Where a repository window's lists are scrolled to, noted by the lists
/// as they are scrolled and read by them as they are made: a list is made
/// anew each time the sidebar comes back to it, and each time its window
/// opens.
@MainActor
@Observable
final class ViewMemory {
    /// Not observed: a list notes its place as it scrolls, and nothing is
    /// drawn from it.
    @ObservationIgnored private(set) var marks: [RememberedList: ScrollMark] = [:]
    /// Counts what the lists have noted, for whoever keeps the window's
    /// state to keep it again.
    private(set) var revision = 0

    func mark(for list: RememberedList) -> ScrollMark? {
        marks[list]
    }

    func note(_ mark: ScrollMark, for list: RememberedList) {
        guard marks[list] != mark else { return }
        marks[list] = mark
        revision += 1
    }

    /// Takes the marks a window was saved with, before its lists are made.
    func restore(_ saved: [RememberedList: ScrollMark]) {
        marks = saved
    }
}

/// Reopening windows the way they were left. Each window keeps its own
/// state in scene storage, which the system gives back when it restores
/// the window after Quit. A window that opens with nothing to restore and
/// no other window open, as after closing the last one and clicking the
/// app in the Dock, or after the system did not restore any, takes the
/// window last seen instead. And a repository opened in any window, from
/// the list of repositories or a link, opens as its last window left it.
@MainActor
enum WindowRestoration {
    /// The repository windows open now.
    static var openWindows = 0

    private static let lastKey = "window.last"
    private static let repositoryKeyPrefix = "window.repository."

    /// What the last window to show a repository showed of it.
    static func remembered(for repository: UUID, in defaults: UserDefaults = .standard) -> SavedWindow? {
        SavedWindow(encoded: defaults.string(forKey: repositoryKeyPrefix + repository.uuidString))
            .flatMap { $0.repository == repository ? $0 : nil }
    }

    static func remember(_ window: SavedWindow, in defaults: UserDefaults = .standard) {
        defaults.set(window.encoded, forKey: repositoryKeyPrefix + window.repository.uuidString)
    }

    /// Forgets a repository no longer listed.
    static func forget(_ repository: UUID, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: repositoryKeyPrefix + repository.uuidString)
    }

    /// The repository window last changed, or the last one closed; `nil`
    /// when that window went back to the list of repositories.
    static var last: SavedWindow? {
        get { SavedWindow(encoded: UserDefaults.standard.string(forKey: lastKey)) }
        set {
            if let encoded = newValue?.encoded {
                UserDefaults.standard.set(encoded, forKey: lastKey)
            } else {
                UserDefaults.standard.removeObject(forKey: lastKey)
            }
        }
    }
}
