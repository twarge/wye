import Foundation
import GitKit
import Testing
@testable import WyeUI

/// A list opens scrolled to where it was left: what is kept of its place,
/// and how the history reads on to be able to go back there.
@MainActor
@Suite struct ScrollMemoryTests {
    @Test func aListAtItsTopKeepsNothingToGoBackTo() {
        let anchor = ScrollMark.Anchor(name: "abc", offset: 0.2)
        let mark = ScrollMark.measured(y: 0.4, anchor: anchor, rows: 3)
        #expect(mark.isAtTop)
        #expect(mark == ScrollMark(y: 0))
        // Pulled past its top, as a list bounces.
        #expect(ScrollMark.measured(y: -30).isAtTop)
    }

    @Test func aListKeepsHowFarDownItWasAndTheRowAtItsTop() {
        // In whole points: nothing finer is worth keeping again for.
        let mark = ScrollMark.measured(y: 1000.3, anchor: ScrollMark.Anchor(name: "abc", offset: 13.6), rows: 41)
        #expect(mark.y == 1000)
        #expect(mark.anchor == ScrollMark.Anchor(name: "abc", offset: 14))
        #expect(mark.rows == 41)
        #expect(!mark.isAtTop)
        // One that holds all its rows from the start says only how far.
        #expect(ScrollMark.measured(y: 1000) == ScrollMark(y: 1000))
        #expect(ScrollMark.measured(y: 1000, rows: 41) == ScrollMark(y: 1000))
    }

    @Test func aMarkSurvivesBeingKept() throws {
        let mark = ScrollMark(y: 1000, anchor: ScrollMark.Anchor(name: "abc", offset: 14), rows: 41)
        #expect(try JSONDecoder().decode(ScrollMark.self, from: JSONEncoder().encode(mark)) == mark)
        // The least of one.
        #expect(try JSONDecoder().decode(ScrollMark.self, from: Data(#"{"y":12}"#.utf8)) == ScrollMark(y: 12))
    }

    @Test func aHistorysRowsHaveNames() throws {
        let id = try #require(OID(hex: String(repeating: "ab", count: 20)))
        let commit = HistoryModel.Item.ID.commit(id)
        let heading = HistoryModel.Item.ID.heading(id)
        #expect(commit.name == id.hex)
        #expect(HistoryModel.Item.ID(name: commit.name) == commit)
        #expect(heading.name != commit.name)
        #expect(HistoryModel.Item.ID(name: heading.name) == heading)
        #expect(HistoryModel.Item.ID(name: "not a row") == nil)
        #expect(HistoryModel.Item.ID(name: "heading:not a commit") == nil)
    }

    @Test func aWindowsListsNoteTheirPlaces() {
        let memory = ViewMemory()
        #expect(memory.mark(for: .history) == nil)
        memory.note(ScrollMark(y: 40), for: .history)
        memory.note(ScrollMark(y: 40), for: .history)
        // Told once of the same place: whoever keeps the window keeps it once.
        #expect(memory.revision == 1)
        memory.note(ScrollMark(y: 80), for: .sidebar)
        #expect(memory.revision == 2)
        #expect(memory.mark(for: .history) == ScrollMark(y: 40))
        #expect(memory.mark(for: .sidebar) == ScrollMark(y: 80))

        memory.restore([.reflog: ScrollMark(y: 5)])
        #expect(memory.mark(for: .history) == nil)
        #expect(memory.mark(for: .reflog) == ScrollMark(y: 5))
    }

    // MARK: The history

    /// A repository with more commits than the history lists at first.
    private struct Scratch {
        let folder: URL
        let repository: Repository
        /// Oldest first.
        let commits: [OID]

        init(commits count: Int) async throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "WyeUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
            repository = try Repository.create(at: folder)
            let identity = GitIdentity(name: "Test Author", email: "author@example.com")
            var made: [OID] = []
            for number in 1...count {
                try Data("\(number)\n".utf8).write(to: folder.appending(path: "a.txt"))
                try await repository.stage(["a.txt"])
                made.append(try await repository.commit(message: "Commit \(number)", as: identity))
            }
            commits = made
        }

        func remove() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// How many commits a history lists, leaving out the headings between them.
    private func listed(_ history: HistoryModel) -> Int {
        history.items.count { if case .commit = $0 { true } else { false } }
    }

    /// Where a commit comes in the list a history shows, counted from one.
    private func row(of id: OID, in history: HistoryModel) -> Int? {
        history.items.firstIndex { $0.id == .commit(id) }.map { $0 + 1 }
    }

    private func mark(at id: OID, rows: Int) -> ScrollMark {
        ScrollMark(y: 4000, anchor: ScrollMark.Anchor(name: HistoryModel.Item.ID.commit(id).name, offset: 6), rows: rows)
    }

    @Test func theHistoryReadsOnToTheCommitThatWasAtItsTop() async throws {
        let count = HistoryModel.firstPageSize + 700
        let scratch = try await Scratch(commits: count)
        defer { scratch.remove() }
        let history = HistoryModel(repository: scratch.repository)
        await history.reload()
        #expect(listed(history) == HistoryModel.firstPageSize)

        // Left with the 150th commit from the top at the top of the list.
        let left = scratch.commits[count - 150]
        #expect(row(of: left, in: history) == nil)
        #expect(await history.readOn(for: mark(at: left, rows: 151)))
        let place = try #require(row(of: left, in: history))
        // That commit and a window's worth below it, and no more: every
        // row the list holds is one it lays out to get there.
        #expect(listed(history) >= 150 + HistoryModel.firstPageSize)
        #expect(history.items.count <= place + HistoryModel.firstPageSize + 1)

        // Read already, there is nothing more to read for it.
        let held = history.items.count
        #expect(await history.readOn(for: mark(at: left, rows: 151)))
        #expect(history.items.count == held)
    }

    @Test func theHistoryGoesBackToACommitPushedDownByNewOnes() async throws {
        let scratch = try await Scratch(commits: 400)
        defer { scratch.remove() }
        let history = HistoryModel(repository: scratch.repository)
        await history.reload()
        // The 200th commit now was the 100th when the list was left: past
        // where it was and the window's worth read below that.
        let left = scratch.commits[400 - 200]
        #expect(await history.readOn(for: mark(at: left, rows: 100)))
        let place = try #require(row(of: left, in: history))
        #expect(history.items.count >= place + HistoryModel.firstPageSize)
    }

    @Test func theHistoryStaysAtItsTopRatherThanReadFarOrForNothing() async throws {
        let count = HistoryModel.deepestRowReopened + 300
        let scratch = try await Scratch(commits: count)
        defer { scratch.remove() }
        let history = HistoryModel(repository: scratch.repository)
        await history.reload()
        let first = history.items.count

        // Further down than a list is taken back to: nothing is read.
        let deep = scratch.commits[10]
        #expect(await !history.readOn(for: mark(at: deep, rows: HistoryModel.deepestRowReopened + 1)))
        #expect(history.items.count == first)
        // A list that could not name the row at its top has nowhere to go.
        #expect(await !history.readOn(for: ScrollMark(y: 4000)))
        #expect(await !history.readOn(for: ScrollMark(y: 4000, anchor: .init(name: "not a row", offset: 0), rows: 80)))
        #expect(history.items.count == first)

        // A commit no longer in this history is looked for only as far as
        // it could have been pushed down.
        let gone = try #require(OID(hex: String(repeating: "1", count: 40)))
        #expect(await !history.readOn(for: mark(at: gone, rows: 80)))
        #expect(history.items.count >= 80 + HistoryModel.mostRowsArrivedAbove)
        #expect(history.items.count < 80 + HistoryModel.mostRowsArrivedAbove + 10)
        #expect(!history.isComplete)
    }

    @Test func aCommitSelectedAsAWindowOpensLeavesTheListWhereItWas() async throws {
        let scratch = try await Scratch(commits: 3)
        defer { scratch.remove() }
        let history = HistoryModel(repository: scratch.repository)
        await history.reload()
        let newest = try #require(scratch.commits.last)

        await history.select(newest, yieldingToRememberedScroll: true)
        #expect(history.selection == newest)
        #expect(history.scrollYieldsToRememberedPlace)
        // One the user goes to is scrolled to, wherever the list was left.
        await history.select(scratch.commits[0])
        #expect(!history.scrollYieldsToRememberedPlace)
    }
}
