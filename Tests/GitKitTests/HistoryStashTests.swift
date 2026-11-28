import Foundation
import GitKit
import Testing

/// A history that lists stashes: each as one commit on the commit it was
/// made on, like the tip of a branch.
@Suite struct HistoryStashTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    @Test func aStashIsOneCommitOnTheCommitItWasMadeOn() async throws {
        defer { fixture.remove() }
        let first = try fixture.commit("a.txt", "one\n", message: "First")
        try fixture.write("two\n", to: "a.txt")
        try fixture.write("new\n", to: "untracked.txt")
        try fixture.git("stash", "push", "--quiet", "--include-untracked", "-m", "set aside")
        let stash = try fixture.git("rev-parse", "stash@{0}")
        let second = try fixture.commit("b.txt", "b\n", message: "Second")
        // git keeps it in three commits: the stash, its index and its untracked files.
        #expect(try fixture.git("rev-list", "--parents", "-1", stash).split(separator: " ").count == 4)

        let repository = try fixture.open()
        let start = try await repository.startHistory(.allReferences, limit: 50, showingStashes: true)
        let listed = start.commits.map(\.id.hex)
        #expect(Set(listed) == [stash, second, first])
        #expect(listed.count == 3)
        // Parents after their children: the stash before the commit it is on.
        #expect(try #require(listed.firstIndex(of: stash)) < (try #require(listed.firstIndex(of: first))))
        #expect(start.commits.first { $0.id.hex == stash }?.parentIDs.map(\.hex) == [first])
        // The page was not short for the commits passed over.
        #expect(try await repository.nextCommits(from: start.cursor, limit: 50).isEmpty)
        await repository.closeHistory(start.cursor)
    }

    @Test func everyStashIsListedAndOnlyWhenAskedFor() async throws {
        defer { fixture.remove() }
        let first = try fixture.commit("a.txt", "one\n", message: "First")
        try fixture.write("two\n", to: "a.txt")
        try fixture.git("stash", "push", "--quiet", "-m", "older")
        let second = try fixture.commit("b.txt", "b\n", message: "Second")
        try fixture.write("three\n", to: "a.txt")
        try fixture.git("stash", "push", "--quiet", "-m", "newer")
        let newer = try fixture.git("rev-parse", "stash@{0}"), older = try fixture.git("rev-parse", "stash@{1}")

        let repository = try fixture.open()
        let start = try await repository.startHistory(.allReferences, limit: 50, showingStashes: true)
        #expect(Set(start.commits.map(\.id.hex)) == [newer, older, second, first])
        #expect(start.commits.first { $0.id.hex == newer }?.parentIDs.map(\.hex) == [second])
        #expect(start.commits.first { $0.id.hex == older }?.parentIDs.map(\.hex) == [first])
        await repository.closeHistory(start.cursor)

        // A history is without them unless it asks, and they are not counted as commits.
        let plain = try await repository.startHistory(.allReferences, limit: 50)
        #expect(plain.commits.map(\.id.hex) == [second, first])
        await repository.closeHistory(plain.cursor)
        #expect(try await repository.commitCount(in: .allReferences) == 2)

        // Nor has one kept to chosen branches.
        let chosen = HistoryOptions(includedReferences: ["refs/heads/main"])
        let kept = try await repository.startHistory(.allReferences, options: chosen, limit: 50, showingStashes: true)
        #expect(kept.commits.map(\.id.hex) == [second, first])
        await repository.closeHistory(kept.cursor)
    }

    @Test func followingFirstParentsStillListsAStash() async throws {
        defer { fixture.remove() }
        let first = try fixture.commit("a.txt", "one\n", message: "First")
        try fixture.write("two\n", to: "a.txt")
        try fixture.git("stash", "push", "--quiet", "-m", "set aside")
        let stash = try fixture.git("rev-parse", "stash@{0}")

        let repository = try fixture.open()
        let options = HistoryOptions(order: .topological, firstParentOnly: true)
        let start = try await repository.startHistory(.allReferences, options: options, limit: 50, showingStashes: true)
        #expect(start.commits.map(\.id.hex) == [stash, first])
        await repository.closeHistory(start.cursor)
    }
}
