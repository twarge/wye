import Foundation
import GitKit
import Testing

/// Moving a local branch forward to the branch it tracks, with nothing
/// fetched and nothing merged.
@Suite struct FastForwardTests {
    let fixture: Fixture
    let first: String
    let second: String

    /// `main` two commits long, standing as the upstream of the others.
    init() throws {
        fixture = try Fixture()
        first = try fixture.commit("a.txt", "one\n", message: "First")
        second = try fixture.commit("a.txt", "two\n", message: "Second")
    }

    /// A branch at the first commit that tracks `main`.
    private func makeBranchBehind(_ name: String) throws {
        try fixture.git("branch", name, first)
        try fixture.git("branch", "--set-upstream-to=main", name)
    }

    @Test func aBranchThatIsNotCheckedOutOnlyMoves() async throws {
        defer { fixture.remove() }
        try makeBranchBehind("topic")

        let repository = try fixture.open()
        let moved = try await repository.fastForwardToUpstream("refs/heads/topic")
        #expect(moved?.hex == second)
        #expect(try fixture.git("rev-parse", "topic") == second)
        #expect(try fixture.git("reflog", "show", "topic", "-1", "--format=%gs") == "merge main: Fast-forward")
        // HEAD and the working tree are where they were.
        #expect(try fixture.git("symbolic-ref", "HEAD") == "refs/heads/main")
        #expect(try fixture.git("status", "--porcelain") == "")

        // Already there: nothing to do, and nothing is said to have moved.
        #expect(try await repository.fastForwardToUpstream("refs/heads/topic") == nil)
    }

    @Test func theCheckedOutBranchTakesTheWorkingTreeAlong() async throws {
        defer { fixture.remove() }
        try makeBranchBehind("topic")
        try fixture.git("checkout", "--quiet", "topic")
        #expect(try fixture.textOfFile("a.txt") == "one\n")

        let moved = try await fixture.open().fastForwardToUpstream("refs/heads/topic")
        #expect(moved?.hex == second)
        #expect(try fixture.git("symbolic-ref", "HEAD") == "refs/heads/topic")
        #expect(try fixture.git("rev-parse", "HEAD") == second)
        #expect(try fixture.textOfFile("a.txt") == "two\n")
        #expect(try fixture.git("status", "--porcelain") == "")
    }

    @Test func localChangesInTheWayStopTheCheckedOutBranch() async throws {
        defer { fixture.remove() }
        try makeBranchBehind("topic")
        try fixture.git("checkout", "--quiet", "topic")
        try fixture.write("mine\n", to: "a.txt")

        let repository = try fixture.open()
        await #expect(throws: GitError.self) {
            try await repository.fastForwardToUpstream("refs/heads/topic")
        }
        #expect(try fixture.git("rev-parse", "topic") == first)
        #expect(try fixture.textOfFile("a.txt") == "mine\n")
    }

    @Test func aBranchWithCommitsOfItsOwnIsRefused() async throws {
        defer { fixture.remove() }
        try makeBranchBehind("topic")
        try fixture.git("checkout", "--quiet", "topic")
        let own = try fixture.commit("b.txt", "own\n", message: "Own")
        try fixture.git("checkout", "--quiet", "main")

        let repository = try fixture.open()
        await #expect(throws: RemoteError.cannotFastForward(branch: "topic", onto: "main")) {
            try await repository.fastForwardToUpstream("refs/heads/topic")
        }
        #expect(try fixture.git("rev-parse", "topic") == own)
    }

    @Test func aBranchThatTracksNothingIsRefused() async throws {
        defer { fixture.remove() }
        try fixture.git("branch", "loose", first)

        let repository = try fixture.open()
        await #expect(throws: RemoteError.noUpstream(branch: "loose")) {
            try await repository.fastForwardToUpstream("refs/heads/loose")
        }
        #expect(try fixture.git("rev-parse", "loose") == first)
    }

    @Test func aBranchAnotherWorktreeHasCheckedOutIsRefused() async throws {
        defer { fixture.remove() }
        try makeBranchBehind("topic")
        let other = fixture.url.deletingLastPathComponent().appending(path: fixture.url.lastPathComponent + "-linked")
        defer { try? FileManager.default.removeItem(at: other) }
        try fixture.git("worktree", "add", "--quiet", other.path, "topic")

        let repository = try fixture.open()
        await #expect(throws: WorktreeError.self) {
            try await repository.fastForwardToUpstream("refs/heads/topic")
        }
        #expect(try fixture.git("rev-parse", "topic") == first)
    }
}
