import Foundation
import GitKit
import Testing
@testable import WyeUI

/// A window reopens to the repository, sidebar item and commit it showed.
@MainActor
@Suite struct WindowRestorationTests {
    /// A repository with `main` one commit ahead of `topic`, opened in a
    /// model that has not read it yet, as a window opening has.
    @MainActor
    private struct Scratch {
        let folder: URL
        let model: RepositoryModel
        let first: OID
        let second: OID
        let topic: String

        init() async throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "WyeUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
            let repository = try Repository.create(at: folder)
            let identity = GitIdentity(name: "Test Author", email: "author@example.com")
            try Data("one\n".utf8).write(to: folder.appending(path: "a.txt"))
            try await repository.stage(["a.txt"])
            first = try await repository.commit(message: "One", as: identity)
            topic = try await repository.createBranch(named: "topic")
            try Data("two\n".utf8).write(to: folder.appending(path: "a.txt"))
            try await repository.stage(["a.txt"])
            second = try await repository.commit(message: "Two", as: identity)

            model = try RepositoryModel(
                bookmark: RepositoryBookmark(name: "Scratch", location: .documents("Scratch")),
                access: RepositoryAccess(url: folder, scoped: false)
            )
        }

        /// What a repository window does as it opens: read the repository,
        /// show the history, then select what it should.
        func open() async {
            await model.refresh()
            if let scope = model.selection?.historyScope {
                await model.history.show(scope)
            }
            await model.revealSelectedReference()
            await model.restoreSelectedCommit()
            await model.selectHeadOnOpening()
        }

        func remove() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    @Test func aSavedWindowSurvivesBeingKept() throws {
        let saved = SavedWindow(repository: UUID(), selection: .branch("refs/heads/topic"),
                                commit: "1111111111111111111111111111111111111111")
        #expect(SavedWindow(encoded: saved.encoded) == saved)
        #expect(SavedWindow(encoded: SavedWindow(repository: UUID(), selection: .stashes).encoded)?.selection == .stashes)
        #expect(SavedWindow(encoded: nil) == nil)
        #expect(SavedWindow(encoded: "not a window") == nil)
    }

    @Test func aWindowSavedBeforeThereWasMoreToKeepStillOpens() throws {
        let id = UUID()
        let old = try #require(SavedWindow(encoded: #"{"repository":"\#(id.uuidString)","commit":"abc"}"#))
        #expect(old == SavedWindow(repository: id, commit: "abc"))
        #expect(old.scroll == nil)
        #expect(old.commitIsHead == nil)
        // And one with nothing more to keep is kept as it always was.
        let encoded = try #require(SavedWindow(repository: id, selection: .history).encoded)
        #expect(!encoded.contains("scroll"))
        #expect(!encoded.contains("commitIsHead"))
        #expect(!encoded.contains("workingCopyFile"))
    }

    @Test func aSavedWindowKeepsItsListsPlacesAndItsFile() throws {
        let saved = SavedWindow(
            repository: UUID(), selection: .workingCopy, commit: nil, commitIsHead: true, workingCopyFile: "Sources/a.swift",
            scroll: [
                .history: ScrollMark(y: 1200, anchor: .init(name: "abc", offset: 6), rows: 90), .sidebar: ScrollMark(y: 40),
            ]
        )
        let encoded = try #require(saved.encoded)
        #expect(SavedWindow(encoded: encoded) == saved)
        // Each list by its name, so that one added later is no trouble.
        #expect(encoded.contains(#""history":{"#))
        #expect(encoded.contains(#""sidebar":{"#))
    }

    @Test func aRepositoryIsRememberedAsItsLastWindowLeftIt() throws {
        let suite = "WyeUITests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (one, two) = (UUID(), UUID())
        #expect(WindowRestoration.remembered(for: one, in: defaults) == nil)

        let first = SavedWindow(repository: one, selection: .reflog, scroll: [.reflog: ScrollMark(y: 300)])
        WindowRestoration.remember(first, in: defaults)
        WindowRestoration.remember(SavedWindow(repository: two, selection: .stashes), in: defaults)
        #expect(WindowRestoration.remembered(for: one, in: defaults) == first)
        #expect(WindowRestoration.remembered(for: two, in: defaults)?.selection == .stashes)
        // The last to say.
        let later = SavedWindow(repository: one, selection: .history)
        WindowRestoration.remember(later, in: defaults)
        #expect(WindowRestoration.remembered(for: one, in: defaults) == later)

        WindowRestoration.forget(one, in: defaults)
        #expect(WindowRestoration.remembered(for: one, in: defaults) == nil)
        #expect(WindowRestoration.remembered(for: two, in: defaults) != nil)
    }

    @Test func aWindowLeftOnTheCheckedOutCommitReopensOnWhateverIsCheckedOutBy() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        // Left when the older commit was the checked-out one.
        model.restore(SavedWindow(repository: model.id, selection: .history, commit: scratch.first.hex, commitIsHead: true))
        // Kept as it was while the history has yet to load.
        #expect(SavedWindow(model).commitIsHead == true)

        await scratch.open()
        #expect(model.history.selection == scratch.second)
        #expect(SavedWindow(model).commit == scratch.second.hex)
        #expect(SavedWindow(model).commitIsHead == true)
        // The commit a window opens with leaves the list where it was left.
        #expect(model.history.scrollYieldsToRememberedPlace)

        // Another commit is that commit, wherever the branch goes.
        model.history.selection = scratch.first
        #expect(SavedWindow(model).commit == scratch.first.hex)
        #expect(SavedWindow(model).commitIsHead == nil)
    }

    @Test func aReopenedWindowTakesItsListsPlacesAndItsFile() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        try Data("changed\n".utf8).write(to: scratch.folder.appending(path: "a.txt"))
        model.restore(SavedWindow(
            repository: model.id, selection: .workingCopy, workingCopyFile: "a.txt",
            scroll: [.history: ScrollMark(y: 300, rows: 20), .workingCopy: ScrollMark(y: 80)]
        ))
        #expect(model.selection == .workingCopy)
        #expect(model.workingCopy.selection == "a.txt")
        #expect(model.viewMemory.mark(for: .history) == ScrollMark(y: 300, rows: 20))
        #expect(model.viewMemory.mark(for: .workingCopy) == ScrollMark(y: 80))

        await scratch.open()
        #expect(model.workingCopy.selection == "a.txt")
        #expect(model.workingCopy.listSelection == [.item("a.txt")])

        // What it keeps next is what its lists say since; one back at its
        // top has nothing to go back to.
        model.viewMemory.note(ScrollMark(y: 0), for: .workingCopy)
        model.viewMemory.note(ScrollMark(y: 500), for: .sidebar)
        let kept = SavedWindow(model)
        #expect(kept.scroll == [.history: ScrollMark(y: 300, rows: 20), .sidebar: ScrollMark(y: 500)])
        #expect(kept.workingCopyFile == "a.txt")
        #expect(SavedWindow(encoded: kept.encoded) == kept)
    }

    @Test func aFileNoLongerChangedIsNotShown() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        model.restore(SavedWindow(repository: model.id, selection: .workingCopy, workingCopyFile: "a.txt"))
        await scratch.open()
        #expect(model.selection == .workingCopy)
        #expect(model.workingCopy.selection == nil)
        #expect(SavedWindow(model).workingCopyFile == nil)
    }

    @Test func aReopenedWindowSelectsTheCommitItHad() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        // On the topic branch, with the newer commit selected rather than
        // the one the branch points at.
        model.restore(SavedWindow(repository: model.id, selection: .branch(scratch.topic), commit: scratch.second.hex))
        #expect(model.selection == .branch(scratch.topic))
        #expect(SavedWindow(model).commit == scratch.second.hex)

        await scratch.open()
        #expect(model.selection == .branch(scratch.topic))
        #expect(model.history.selection == scratch.second)
        #expect(model.commitToRestore == nil)
    }

    @Test func aNewWindowSelectsTheCheckedOutBranch() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        await scratch.open()
        #expect(model.selection == .history)
        #expect(model.history.selection == scratch.second)

        // Once: a selection the user cleared stays cleared.
        model.history.selection = nil
        await scratch.open()
        #expect(model.history.selection == nil)
    }

    @Test func aBranchSelectsItsCommitWhenNoneWasSaved() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        model.restore(SavedWindow(repository: model.id, selection: .branch(scratch.topic)))
        await scratch.open()
        #expect(model.history.selection == scratch.first)
        // The branch a window reopens on leaves its list where it was left…
        #expect(model.history.scrollYieldsToRememberedPlace)

        // …and one selected since is scrolled to.
        let main = try #require(model.snapshot?.head.branchName)
        model.selection = .branch(main)
        await scratch.open()
        #expect(model.history.selection == scratch.second)
        #expect(!model.history.scrollYieldsToRememberedPlace)
    }

    @Test func aCommitWaitsForTheHistoryToBeShown() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        model.restore(SavedWindow(repository: model.id, selection: .reflog, commit: scratch.first.hex))
        await scratch.open()
        #expect(model.selection == .reflog)
        #expect(model.commitToRestore == scratch.first)

        model.selection = .history
        await scratch.open()
        #expect(model.history.selection == scratch.first)
        #expect(model.commitToRestore == nil)
    }

    @Test func aBranchThatIsGoneGivesTheHistory() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        model.restore(SavedWindow(repository: model.id, selection: .branch("refs/heads/gone")))
        await scratch.open()
        #expect(model.selection == .history)
    }

    @Test func anotherRepositorysWindowIsLeftAlone() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        model.restore(SavedWindow(repository: UUID(), selection: .reflog, commit: scratch.first.hex))
        #expect(model.selection == .history)
        #expect(model.commitToRestore == nil)
    }
}
