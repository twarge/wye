import Foundation
import GitKit
import Testing

/// A history that lists lost commits: those only a reflog still leads to,
/// in among the others.
@Suite struct HistoryLostCommitTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    @Test func aCommitLeftBehindByAResetIsListedOnlyWhenAskedFor() async throws {
        defer { fixture.remove() }
        let first = try fixture.commit("a.txt", "one\n", message: "First")
        let dropped = try fixture.commit("a.txt", "two\n", message: "Dropped")
        try fixture.git("reset", "--quiet", "--hard", first)
        let second = try fixture.commit("b.txt", "b\n", message: "Second")

        let repository = try fixture.open()
        let plain = try await repository.startHistory(.allReferences, limit: 50)
        #expect(Set(plain.commits.map(\.id.hex)) == [second, first])
        #expect(plain.lost.isEmpty)
        await repository.closeHistory(plain.cursor)

        let start = try await repository.startHistory(.allReferences, limit: 50, showingLostCommits: true)
        let listed = start.commits.map(\.id.hex)
        #expect(Set(listed) == [second, dropped, first])
        #expect(listed.count == 3)
        #expect(start.lost.map(\.hex) == [dropped])
        // Parents after their children: on the commit it was made on.
        #expect(try #require(listed.firstIndex(of: dropped)) < (try #require(listed.firstIndex(of: first))))
        await repository.closeHistory(start.cursor)
    }

    @Test func theCommitsOfADeletedBranchAreLostAndThoseOfAMergedOneAreNot() async throws {
        defer { fixture.remove() }
        let first = try fixture.commit("a.txt", "one\n", message: "First")
        let main = try fixture.git("rev-parse", "--abbrev-ref", "HEAD")
        try fixture.git("checkout", "--quiet", "-b", "gone")
        let older = try fixture.commit("b.txt", "b\n", message: "Older on gone")
        let newer = try fixture.commit("b.txt", "bb\n", message: "Newer on gone")
        try fixture.git("checkout", "--quiet", "-b", "kept", first)
        let kept = try fixture.commit("c.txt", "c\n", message: "On kept")
        try fixture.git("checkout", "--quiet", main)
        try fixture.git("branch", "--quiet", "-D", "gone")

        let repository = try fixture.open()
        let start = try await repository.startHistory(.allReferences, limit: 50, showingLostCommits: true)
        // The older one is reached through the newer: no reflog entry of
        // its own is needed to list it.
        #expect(Set(start.commits.map(\.id.hex)) == [first, older, newer, kept])
        #expect(Set(start.lost.map(\.hex)) == [older, newer])
        await repository.closeHistory(start.cursor)
    }

    @Test func aHistoryKeptToChosenBranchesListsNone() async throws {
        defer { fixture.remove() }
        let first = try fixture.commit("a.txt", "one\n", message: "First")
        _ = try fixture.commit("a.txt", "two\n", message: "Dropped")
        try fixture.git("reset", "--quiet", "--hard", first)
        let main = try fixture.git("rev-parse", "--symbolic-full-name", "HEAD")

        let repository = try fixture.open()
        let options = HistoryOptions(includedReferences: [main])
        let start = try await repository.startHistory(.allReferences, options: options, limit: 50, showingLostCommits: true)
        #expect(start.commits.map(\.id.hex) == [first])
        #expect(start.lost.isEmpty)
        await repository.closeHistory(start.cursor)
    }

    @Test func aStashIsNotLost() async throws {
        defer { fixture.remove() }
        let first = try fixture.commit("a.txt", "one\n", message: "First")
        try fixture.write("two\n", to: "a.txt")
        try fixture.git("stash", "push", "--quiet", "-m", "set aside")
        let stash = try fixture.git("rev-parse", "stash@{0}")

        let repository = try fixture.open()
        let start = try await repository.startHistory(
            .allReferences, limit: 50, showingStashes: true, showingLostCommits: true
        )
        #expect(Set(start.commits.map(\.id.hex)) == [stash, first])
        #expect(start.lost.isEmpty)
        await repository.closeHistory(start.cursor)
    }
}
