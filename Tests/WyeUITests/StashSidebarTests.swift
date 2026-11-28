import Foundation
import GitKit
import Testing
@testable import WyeUI

/// Stashes in the sidebar and the history: each is a row of the sidebar's
/// Stashes section, and selecting it selects its commit in the history,
/// where it has a badge.
@MainActor
@Suite struct StashSidebarTests {
    /// A repository with two commits and a stash made between them.
    @MainActor
    private struct Scratch {
        let folder: URL
        let repository: Repository
        let model: RepositoryModel
        let first: OID
        let stash: OID

        init() async throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "WyeUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
            repository = try Repository.create(at: folder)
            let identity = GitIdentity(name: "Test Author", email: "author@example.com")
            // The repository's own: a stash's author is read from configuration.
            try await repository.setLocalIdentity(identity)
            try Data("one\n".utf8).write(to: folder.appending(path: "a.txt"))
            try await repository.stage(["a.txt"])
            first = try await repository.commit(message: "One", as: identity)
            try Data("set aside\n".utf8).write(to: folder.appending(path: "a.txt"))
            stash = try await repository.saveStash(message: "set aside")
            try Data("b\n".utf8).write(to: folder.appending(path: "b.txt"))
            try await repository.stage(["b.txt"])
            _ = try await repository.commit(message: "Two", as: identity)

            model = try RepositoryModel(
                bookmark: RepositoryBookmark(name: "Scratch", location: .documents("Scratch")),
                access: RepositoryAccess(url: folder, scoped: false)
            )
        }

        /// What a repository window does as it opens and whenever the
        /// sidebar's selection changes: read the repository, show the
        /// history, then select what it should.
        func show() async {
            await model.refresh()
            if let scope = model.selection?.historyScope {
                await model.history.show(scope)
            }
            await model.revealSelectedReference()
        }

        func remove() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    @Test func theHistoryListsAStashOnTheCommitItWasMadeOnWithABadge() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        await scratch.show()

        let row = try #require(model.history.loadedCommits.first { $0.id == scratch.stash })
        #expect(row.parentIDs == [scratch.first])
        // Under git's own message for it, which names the branch it was made on.
        let message = try #require(model.snapshot?.stashes.first?.message)
        #expect(message.hasSuffix(": set aside"))
        #expect(Set(model.history.loadedCommits.map(\.summary)) == [message, "One", "Two"])
        #expect(model.refLabels[scratch.stash] == [RefLabel(name: "Stash", kind: .stash)])
        // Counted as the commits it holds, not the stash.
        await model.history.reload()
        #expect(model.history.commitCount == 2)
    }

    @Test func selectingAStashSelectsItsCommitInTheHistory() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        await scratch.show()
        let stash = try #require(model.snapshot?.stashes.first)
        #expect(stash.id == scratch.stash)
        #expect(model.history.selection == nil)

        model.selection = stash.sidebarItem
        #expect(model.selection?.historyScope == .allReferences)
        await scratch.show()
        #expect(model.history.selection == scratch.stash)
        #expect(model.selectedStash == stash)
    }

    @Test func askingForTheStashesShowsTheNewest() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        // Before the repository is read there is none to show.
        model.selection = .stashes
        #expect(model.selection == .history)

        await scratch.show()
        model.selection = .stashes
        #expect(model.selection == .stash(scratch.stash.hex))
    }

    @Test func droppingTheSelectedStashGoesBackToTheHistory() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        await scratch.show()
        let stash = try #require(model.snapshot?.stashes.first)
        model.selection = stash.sidebarItem
        await scratch.show()

        await model.drop(stash)
        #expect(model.selection == .history)
        #expect(model.snapshot?.stashes.isEmpty == true)
        // Read again without it.
        #expect(!model.history.loadedCommits.contains { $0.id == scratch.stash })
        #expect(model.refLabels[scratch.stash] == nil)
    }

    @Test func aRestoredStashThatIsGoneGivesWayToTheHistory() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        let gone = SidebarItem.stash("1111111111111111111111111111111111111111")
        #expect(SavedWindow(encoded: SavedWindow(repository: model.id, selection: gone).encoded)?.selection == gone)
        model.restore(SavedWindow(repository: model.id, selection: gone))
        await scratch.show()
        #expect(model.selection == .history)
    }

    @Test func aSnapshotSaysSo() {
        let commit = OID(hex: "2222222222222222222222222222222222222222")!
        var snapshot = RepositorySnapshot(head: .detached(commit), branches: [])
        snapshot.stashes = [Stash(id: commit, index: 0, message: "On main: \(Stash.snapshotMarker)before the rebase", date: .now)]
        #expect(RefLabel.labels(in: snapshot)[commit] == [
            RefLabel(name: "HEAD", kind: .head), RefLabel(name: "Snapshot", kind: .stash)
        ])
        // A stash made or dropped is a reason to read the history again.
        var without = snapshot
        without.stashes = []
        #expect(snapshot.historySource != without.historySource)
    }
}
