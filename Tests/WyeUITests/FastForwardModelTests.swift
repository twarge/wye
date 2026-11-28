import Foundation
import GitKit
import Testing
@testable import WyeUI

/// Fast-Forward on a local branch's menu: the branch moves to the branch
/// it tracks, and Undo puts it back.
@MainActor
@Suite struct FastForwardModelTests {
    /// A repository whose `topic` is one commit behind the branch it
    /// tracks, the one checked out.
    @MainActor
    private struct Scratch {
        let folder: URL
        let repository: Repository
        let model: RepositoryModel
        let first: OID
        let second: OID
        let topic: String

        init() async throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "WyeUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
            repository = try Repository.create(at: folder)
            let identity = GitIdentity(name: "Test Author", email: "author@example.com")
            try await repository.setLocalIdentity(identity)
            try Data("one\n".utf8).write(to: folder.appending(path: "a.txt"))
            try await repository.stage(["a.txt"])
            first = try await repository.commit(message: "One", as: identity)
            topic = try await repository.createBranch(named: "topic")
            try Data("two\n".utf8).write(to: folder.appending(path: "a.txt"))
            try await repository.stage(["a.txt"])
            second = try await repository.commit(message: "Two", as: identity)
            let current = try #require(try await repository.snapshot().head.branchName)
            try await repository.setUpstream(of: topic, to: current)

            model = try RepositoryModel(
                bookmark: RepositoryBookmark(name: "Scratch", location: .documents("Scratch")),
                access: RepositoryAccess(url: folder, scoped: false)
            )
            await model.refresh()
        }

        func target(of branch: String) -> OID? {
            model.snapshot?.branches.first { $0.id == branch }?.target
        }

        func remove() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    @Test func aBranchBehindItsUpstreamMovesForwardAndUndoPutsItBack() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = scratch.model
        let upstream = try #require(model.snapshot?.branches.first { $0.id == scratch.topic }?.upstream)
        #expect(upstream.behind == 1 && upstream.ahead == 0)

        await model.fastForwardToUpstream(scratch.topic)
        #expect(scratch.target(of: scratch.topic) == scratch.second)
        #expect(model.undoStack.nextUndo?.title == "Fast-Forward")

        await model.undo()
        if let pending = model.undoStack.pendingConfirmation { await model.confirm(pending) }
        #expect(scratch.target(of: scratch.topic) == scratch.first)
    }
}
