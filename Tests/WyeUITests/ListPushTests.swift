import Foundation
import GitKit
import Testing
@testable import WyeUI

/// Push from the list of repositories: the repository is opened for its
/// Push sheet, and what the sheet settles on goes to the remote.
@MainActor
@Suite struct ListPushTests {
    /// A repository in the library's Documents, cloned from a bare
    /// `origin`, with a commit `origin` lacks.
    @MainActor
    private struct Scratch {
        let folder: URL
        let origin: URL
        let work: Repository
        let identity = GitIdentity(name: "Test Author", email: "author@example.com")
        let library: RepositoryLibrary

        init() async throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "WyeUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
            let seedURL = folder.appending(path: "seed", directoryHint: .isDirectory)
            origin = folder.appending(path: "origin.git", directoryHint: .isDirectory)
            let workURL = folder.appending(path: "Documents/app", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: workURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let seed = try Repository.create(at: seedURL)
            try Data("one\n".utf8).write(to: seedURL.appending(path: "a.txt"))
            try await seed.stage(["a.txt"])
            _ = try await seed.commit(message: "One", as: identity)
            try Self.git("clone", "--quiet", "--bare", seedURL.path(percentEncoded: false), origin.path(percentEncoded: false))
            work = try await Repository.clone(from: origin.path(percentEncoded: false), to: workURL)
            try await work.setLocalIdentity(identity)
            library = RepositoryLibrary(
                storage: folder.appending(path: "Repositories.json"),
                documents: folder.appending(path: "Documents"), filesStorage: nil
            )
        }

        /// Commits a change in the work repository.
        func commit(_ text: String) async throws -> OID {
            try Data(text.utf8).write(to: work.url.appending(path: "a.txt"))
            try await work.stage(["a.txt"])
            return try await work.commit(message: text, as: identity)
        }

        /// The checked-out branch's name, as people write it: `main`, or
        /// whatever the machine's git names a new repository's first branch.
        func branch() async throws -> String {
            let reference = try #require(try await work.snapshot().head.branchName)
            return String(reference.dropFirst("refs/heads/".count))
        }

        /// What that branch points at on `origin`.
        func originTip() async throws -> String {
            try Self.git("-C", origin.path(percentEncoded: false), "rev-parse", "refs/heads/\(try await branch())")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        @discardableResult
        static func git(_ arguments: String...) throws -> String {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/git")
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = Pipe()
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }

        func remove() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// A model that asks no service: no account is signed in.
    private func reviews() -> ReviewModel {
        let nobody = AccountStore(secrets: MemorySecretStore(), preferences: MemoryAccountPreferences())
        return ReviewModel(requests: ReviewRequests(accounts: nobody, transport: OfflineTransport()))
    }

    @Test func aPushSettledOnInTheSheetGoesToTheRemote() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let second = try await scratch.commit("two\n")
        let bookmark = try #require(scratch.library.bookmarks.first { $0.name == "app" })
        let reviews = reviews()
        let pushes = ListPushes(reviews: reviews)
        let notices = NoticeCenter()

        await pushes.choose(bookmark, in: scratch.library, notices: notices)
        let repository = try #require(pushes.choosing)
        let request = try #require(repository.defaultPushRequest)
        let branch = try await scratch.branch()
        #expect(request.branch == "refs/heads/\(branch)")
        #expect(request.target == PushTarget(remote: "origin", branch: branch))
        #expect(!request.setsUpstream && !request.force)
        // The sheet goes as it pushes.
        pushes.choosing = nil

        await pushes.run(request, on: repository, in: scratch.library, notices: notices)
        #expect(try await scratch.originTip() == second.hex)
        #expect(notices.notices.map(\.title) == ["Pushed “app”"])
        // With every tag or not, as the setting says.
        #expect(notices.notices.first?.message.hasPrefix("Pushed “\(branch)” to “origin/\(branch)”") == true)
        #expect(reviews.reviews[bookmark.id]?.ahead == 0)
        #expect(reviews.pushing.isEmpty)
        #expect(pushes.running.isEmpty)
        #expect(OpenRepositories.models(for: bookmark.id).isEmpty)
    }

    @Test func anOptionClickPushesWithoutTheSheet() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let second = try await scratch.commit("two\n")
        let bookmark = try #require(scratch.library.bookmarks.first { $0.name == "app" })
        let pushes = ListPushes(reviews: reviews())
        let notices = NoticeCenter()

        await pushes.choose(bookmark, in: scratch.library, notices: notices, straightAway: true)
        #expect(pushes.choosing == nil)
        #expect(try await scratch.originTip() == second.hex)
        #expect(notices.notices.first?.title == "Pushed “app”")
    }

    @Test func aRejectedPushSaysSoNamingTheRepository() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        // Someone else's commit on origin, not fetched here.
        let other = scratch.folder.appending(path: "other", directoryHint: .isDirectory)
        try Scratch.git("clone", "--quiet", scratch.origin.path(percentEncoded: false), other.path(percentEncoded: false))
        try Data("theirs\n".utf8).write(to: other.appending(path: "b.txt"))
        try Scratch.git("-C", other.path(percentEncoded: false), "add", "b.txt")
        try Scratch.git(
            "-C", other.path(percentEncoded: false), "-c", "user.name=Other", "-c", "user.email=other@example.com",
            "commit", "--quiet", "-m", "Theirs"
        )
        try Scratch.git("-C", other.path(percentEncoded: false), "push", "--quiet", "origin", "HEAD")
        let theirs = try await scratch.originTip()
        _ = try await scratch.commit("mine\n")
        let bookmark = try #require(scratch.library.bookmarks.first { $0.name == "app" })
        let pushes = ListPushes(reviews: reviews())
        let notices = NoticeCenter()

        await pushes.choose(bookmark, in: scratch.library, notices: notices, straightAway: true)
        #expect(try await scratch.originTip() == theirs)
        let failure = try #require(notices.notices.first)
        #expect(failure.kind == .failure, "\(notices.notices.map(\.title))")
        #expect(failure.title == "Couldn’t Push “app”")
        #expect(!notices.notices.contains { $0.kind == .success })
    }
}
