import Foundation
import GitKit
import Testing
@testable import WyeUI

/// The board of repositories: each stands in the first column that
/// applies, in the order its work goes.
@Suite struct RepositoryBoardTests {
    private func review(
        files: Int = 0, ahead: Int = 0, behind: Int = 0, upstream: String? = "origin/main", otherBehind: Bool = false,
        failedChecks: Bool = false, reviewRequests: Bool = false
    ) throws -> RepositoryReview {
        let commit = try #require(OID(hex: String(repeating: "a", count: 40)))
        var review = RepositoryReview(
            id: UUID(), name: "app", branch: "main", upstream: upstream, hasRemote: true,
            entries: (0..<files).map { StatusEntry(path: "f\($0).txt", staged: nil, unstaged: .modified) },
            commits: [], ahead: ahead, behind: behind
        )
        if otherBehind {
            review.otherBranches = [BranchToPull(name: "release", upstream: "origin/release", behind: 2)]
        }
        if failedChecks {
            review.failedChecks = [FailedCheck(branch: "main", upstream: "origin/main", commit: commit, webURL: nil)]
        }
        if reviewRequests {
            review.reviewRequests = [ReviewRequest(
                repository: "example/app", kind: .github, number: 7, title: "Fix", author: nil, isDraft: false,
                updatedAt: .now, webURL: nil
            )]
        }
        return review
    }

    @Test func aRepositoryStandsWhereItsWorkIs() throws {
        #expect(BoardColumn.of(try review(), isMissing: false) == .upToDate)
        #expect(BoardColumn.of(try review(files: 2, ahead: 1, behind: 3), isMissing: false) == .changes)
        #expect(BoardColumn.of(try review(ahead: 1, behind: 3), isMissing: false) == .toPush)
        // A branch with a remote and no upstream is to be published.
        #expect(BoardColumn.of(try review(upstream: nil), isMissing: false) == .toPush)
        #expect(BoardColumn.of(try review(behind: 3, failedChecks: true), isMissing: false) == .toPull)
        #expect(BoardColumn.of(try review(otherBehind: true), isMissing: false) == .toPull)
        #expect(BoardColumn.of(try review(failedChecks: true), isMissing: false) == .checksAndReviews)
        #expect(BoardColumn.of(try review(reviewRequests: true), isMissing: false) == .checksAndReviews)
    }

    @Test func aColumnListsTheMostRecentlyPushedFirst() {
        let now = Date.now
        let pushed: [String: Date] = [
            "old": now.addingTimeInterval(-3 * 24 * 60 * 60), "new": now, "middle": now.addingTimeInterval(-60 * 60),
        ]
        let bookmarks = ["beta", "old", "alpha", "new", "middle"].map { name in
            RepositoryBookmark(name: name, location: .documents(name))
        }
        let sorted = BoardColumn.sortedByLastPush(bookmarks) { pushed[$0.name] }
        // Never pushed, or not read yet: after the rest, by name.
        #expect(sorted.map(\.name) == ["new", "middle", "old", "alpha", "beta"])
    }

    @Test func oneNotReadOrGoneIsUnknown() throws {
        #expect(BoardColumn.of(nil, isMissing: false) == .unknown)
        #expect(BoardColumn.of(try review(files: 1), isMissing: true) == .unknown)
    }

    @Test func everyRepositoryWithSomethingToLookAtIsInAColumnForIt() throws {
        // What the list folds away under a row is what puts a card in a
        // column before Up to Date.
        for review in [
            try review(files: 1), try review(ahead: 1), try review(upstream: nil), try review(behind: 1),
            try review(otherBehind: true), try review(failedChecks: true), try review(reviewRequests: true),
        ] {
            #expect(review.needsAttention)
            #expect(BoardColumn.of(review, isMissing: false) != .upToDate)
        }
        #expect(!(try review()).needsAttention)
    }
}
