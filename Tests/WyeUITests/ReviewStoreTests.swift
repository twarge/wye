import Foundation
import GitKit
import Synchronization
import Testing
@testable import WyeUI

/// Set from wherever an observation is told of a change.
private final class Flag: Sendable {
    private let value = Mutex(false)

    var isSet: Bool { value.withLock { $0 } }

    func set() {
        value.withLock { $0 = true }
    }
}

/// The list of repositories opens with what it knew: the repositories as
/// last read, their captions, and the rows left open, each kept between
/// launches. Nothing here reaches a service, the Keychain or the app's own
/// files.
@MainActor
@Suite struct ReviewStoreTests {
    /// A clone, listed in a library of its own, with one file changed and
    /// not committed.
    @MainActor
    private struct Scratch {
        let folder: URL
        let work: Repository
        let library: RepositoryLibrary
        let store: CachedFile<SavedReviews>

        var workURL: URL { folder.appending(path: "Documents/work", directoryHint: .isDirectory) }
        var ids: [UUID] { library.listedBookmarks.map(\.id) }

        init() async throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "WyeUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
            let originURL = folder.appending(path: "origin", directoryHint: .isDirectory)
            let workURL = folder.appending(path: "Documents/work", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: workURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let identity = GitIdentity(name: "Test Author", email: "author@example.com")
            let origin = try Repository.create(at: originURL)
            try Data("one\n".utf8).write(to: originURL.appending(path: "a.txt"))
            try await origin.stage(["a.txt"])
            _ = try await origin.commit(message: "One", as: identity)
            work = try await Repository.clone(from: originURL.path(percentEncoded: false), to: workURL)
            try Data("changed\n".utf8).write(to: workURL.appending(path: "a.txt"))
            library = RepositoryLibrary(
                storage: folder.appending(path: "Repositories.json"),
                documents: folder.appending(path: "Documents"), filesStorage: nil
            )
            store = CachedFile(url: folder.appending(path: "Caches/Reviews.json"))
        }

        func remove() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// A model that asks no service: no account is signed in.
    private func model(store: CachedFile<SavedReviews>?) -> ReviewModel {
        let nobody = AccountStore(secrets: MemorySecretStore(), preferences: MemoryAccountPreferences())
        return ReviewModel(requests: ReviewRequests(accounts: nobody, transport: OfflineTransport()), store: store)
    }

    /// Waits for what is written a moment after a change, but not forever.
    private func eventually(_ isSo: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(20)
        while !isSo() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    // MARK: The file

    @Test func aFileKeepsWhatItIsGiven() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "WyeUITests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        // In a folder that is not there yet.
        let file = CachedFile<[String: Int]>(url: folder.appending(path: "Deep/Kept.json"))
        #expect(file.load() == nil)
        file.save(["a": 1])
        #expect(file.load() == ["a": 1])
        file.save(["b": 2])
        #expect(file.load() == ["b": 2])
        // What is not what it kept is as good as nothing.
        try Data("not json".utf8).write(to: file.url)
        #expect(file.load() == nil)
    }

    // MARK: The repositories

    @Test func theNextListStartsWithWhatTheLastOneKnew() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let bookmarks = scratch.library.listedBookmarks
        let id = try #require(bookmarks.first?.id)

        let first = model(store: scratch.store)
        #expect(!first.knows(scratch.ids))
        await first.load(bookmarks, from: scratch.library)
        #expect(first.hasLoaded)
        #expect(first.reviews[id]?.entries.map(\.path) == ["a.txt"])
        #expect(first.reviews[id]?.lastModified != nil)
        #expect(await eventually { scratch.store.load()?.reviews.count == 1 })

        // As at the next launch: nothing read yet, and all of it known.
        let second = model(store: scratch.store)
        #expect(!second.hasLoaded)
        #expect(second.knows(scratch.ids))
        #expect(second.reviews == first.reviews)
        #expect(second.needingAttention.map(\.name) == ["work"])
        // A repository added since is not.
        #expect(!second.knows(scratch.ids + [UUID()]))

        // Read again with nothing changed, the list is told of nothing:
        // what was kept is what is read, to the moment a file was written.
        let changed = Flag()
        withObservationTracking {
            _ = second.reviews
            _ = second.missing
        } onChange: {
            changed.set()
        }
        await second.load(bookmarks, from: scratch.library)
        #expect(second.hasLoaded)
        #expect(!changed.isSet)

        // And of what has changed since.
        try Data("new\n".utf8).write(to: scratch.workURL.appending(path: "b.txt"))
        await second.load(bookmarks, from: scratch.library)
        #expect(changed.isSet)
        #expect(second.reviews[id]?.entries.map(\.path).sorted() == ["a.txt", "b.txt"])
        #expect(await eventually { scratch.store.load()?.reviews.first?.entries.count == 2 })
    }

    @Test func aRepositoryWhoseFolderIsGoneIsKnownToBeMissing() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let bookmarks = scratch.library.listedBookmarks
        try FileManager.default.removeItem(at: scratch.workURL.appending(path: ".git"))

        let first = model(store: scratch.store)
        await first.load(bookmarks, from: scratch.library)
        #expect(first.missing == Set(scratch.ids))
        #expect(await eventually { scratch.store.load()?.missing == scratch.ids })

        let second = model(store: scratch.store)
        #expect(second.missing == Set(scratch.ids))
        #expect(second.reviews.isEmpty)
        #expect(second.knows(scratch.ids))
    }

    @Test func whatAnotherVersionKeptIsNotRead() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let first = model(store: scratch.store)
        await first.load(scratch.library.listedBookmarks, from: scratch.library)
        #expect(await eventually { scratch.store.load() != nil })

        var saved = try #require(scratch.store.load())
        saved.version = SavedReviews.currentVersion + 1
        scratch.store.save(saved)
        let second = model(store: scratch.store)
        #expect(second.reviews.isEmpty)
        #expect(!second.knows(scratch.ids))
    }

    @Test func aModelWithNowhereToKeepItStartsKnowingNothing() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let model = model(store: nil)
        #expect(!model.knows(scratch.ids))
        await model.load(scratch.library.listedBookmarks, from: scratch.library)
        #expect(model.reviews.count == 1)
        #expect(model.knows(scratch.ids))
        // Once everything has been read, it knows of whatever it is asked.
        #expect(model.knows(scratch.ids + [UUID()]))
    }

    @Test func listsThatAskTogetherAreServedByOneRead() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        let bookmarks = scratch.library.listedBookmarks
        let model = model(store: nil)
        // Two windows' lists, and one that asks the services again.
        async let one: Void = model.load(bookmarks, from: scratch.library)
        async let two: Void = model.load(bookmarks, from: scratch.library)
        async let three: Void = model.load(bookmarks, from: scratch.library, asksAgain: true)
        _ = await (one, two, three)
        #expect(model.hasLoaded)
        #expect(!model.isLoading)
        #expect(model.reviews.count == 1)
        // And one that asks once they are done.
        await model.load(bookmarks, from: scratch.library)
        #expect(model.reviews.count == 1)
    }

    @Test func whatAServiceLastSaidStandsUntilItAnswersAgain() async throws {
        let scratch = try await Scratch()
        defer { scratch.remove() }
        try await scratch.work.setURL("https://github.com/octo/project.git", ofRemote: "origin")
        let bookmarks = scratch.library.listedBookmarks
        let id = try #require(bookmarks.first?.id)
        let accounts = AccountStore(secrets: MemorySecretStore(), preferences: MemoryAccountPreferences())
        try accounts.save(
            HostingAccount(kind: .github, host: "github.com", login: "octo", signIn: .token), secret: HostingSecret(token: "tok")
        )
        let nobody = AccountStore(secrets: MemorySecretStore(), preferences: MemoryAccountPreferences())
        let stub = StubTransport()
        stub.on("POST", "/graphql", json: ReviewRequestsTests.searchJSON(nodes: GitHubServiceTests.graphPullRequest))

        // The checks are another test's: here no account reads them.
        let asked = ReviewRequests(accounts: accounts, transport: stub)
        let first = ReviewModel(
            requests: asked, checks: ReviewChecks(accounts: nobody, transport: stub, gate: asked.gate), store: scratch.store
        )
        await first.load(bookmarks, from: scratch.library)
        #expect(first.reviews[id]?.reviewRequests.map(\.reference) == ["#12"])
        #expect(await eventually { scratch.store.load()?.reviews.first?.reviewRequests.count == 1 })

        // At the next launch, with no network: it is listed from the start,
        // and a service that cannot be asked takes nothing away.
        let offline = ReviewRequests(accounts: accounts, transport: OfflineTransport())
        let second = ReviewModel(
            requests: offline, checks: ReviewChecks(accounts: nobody, transport: stub, gate: offline.gate), store: scratch.store
        )
        #expect(second.reviews[id]?.reviewRequests.map(\.reference) == ["#12"])
        await second.load(bookmarks, from: scratch.library)
        #expect(second.reviews[id]?.reviewRequests.map(\.reference) == ["#12"])

        // Signed out, there is nobody's review to wait for.
        let third = model(store: scratch.store)
        #expect(third.reviews[id]?.reviewRequests.count == 1)
        await third.load(bookmarks, from: scratch.library)
        #expect(third.reviews[id]?.reviewRequests.isEmpty == true)
    }

    // MARK: Captions

    private func review(id: UUID = UUID(), files: [String] = ["a.txt"], modified: Date? = .now) -> RepositoryReview {
        RepositoryReview(
            id: id, name: "work", branch: "main", upstream: nil, hasRemote: false,
            entries: files.map { StatusEntry(path: $0, staged: nil, unstaged: .modified) },
            commits: [], ahead: 0, behind: 0, lastModified: modified
        )
    }

    @Test func aCaptionsChangesAreKnownByTheSameNameInAnyRun() throws {
        let review = review()
        let digest = ReviewCaptions.Key(review).digest
        #expect(digest.count == 64)
        #expect(ReviewCaptions.Key(review).digest == digest)
        // As the list keeps a repository between launches.
        let kept = try JSONDecoder().decode(RepositoryReview.self, from: JSONEncoder().encode(review))
        #expect(kept == review)
        #expect(ReviewCaptions.Key(kept).digest == digest)

        // Another file, the same file written again, or another side of it.
        #expect(ReviewCaptions.Key(self.review(id: review.id, files: ["b.txt"], modified: review.lastModified)).digest != digest)
        let later = review.lastModified?.addingTimeInterval(1)
        #expect(ReviewCaptions.Key(self.review(id: review.id, modified: later)).digest != digest)
        var staged = review
        staged.entries = [StatusEntry(path: "a.txt", staged: .modified, unstaged: nil)]
        #expect(ReviewCaptions.Key(staged).digest != digest)
        // What is said elsewhere of the repository is not its changes.
        var renamed = review
        renamed.name = "other"
        renamed.behind = 3
        #expect(ReviewCaptions.Key(renamed).digest == digest)
    }

    @Test func aCaptionKeptForTheseChangesIsShownAndNotWrittenAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "WyeUITests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CachedFile<SavedCaptions>(url: folder.appending(path: "Captions.json"))
        // No repository is listed, so nothing here is given to the model.
        let library = RepositoryLibrary(
            storage: folder.appending(path: "Repositories.json"), documents: folder.appending(path: "Documents"),
            filesStorage: nil
        )
        let same = review()
        let changed = review()
        let gone = UUID()
        store.save(SavedCaptions(captions: [
            same.id: .init(digest: ReviewCaptions.Key(same).digest, text: "Adds a thing"),
            changed.id: .init(digest: "what it was written from then", text: "Fixes another"),
            gone: .init(digest: "x", text: "Removes a third"),
        ]))

        let captions = ReviewCaptions(store: store)
        // From the start, before this run has looked at anything.
        #expect(captions.caption(for: same.id) == "Adds a thing")
        #expect(captions.caption(for: changed.id) == "Fixes another")

        await captions.describe(same, in: library)
        #expect(captions.caption(for: same.id) == "Adds a thing")
        // Written from other changes, it no longer describes these.
        await captions.describe(changed, in: library)
        #expect(captions.caption(for: changed.id) == nil)
        // One of a repository no longer listed goes too.
        captions.retain([same.id, changed.id])
        #expect(captions.caption(for: gone) == nil)

        #expect(await eventually { store.load()?.captions.keys.sorted { $0.uuidString < $1.uuidString } == [same.id] })
        #expect(store.load()?.captions[same.id]?.text == "Adds a thing")
        #expect(ReviewCaptions(store: store).caption(for: same.id) == "Adds a thing")
    }

    // MARK: Rows left open

    @Test func theRowsLeftOpenAreOpenInTheNextList() throws {
        let suite = "WyeUITests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (one, two) = (UUID(), UUID())

        let expansion = ReviewExpansion(defaults: defaults)
        #expect(expansion.expanded.isEmpty)
        expansion.expanded = [one, two]
        #expect(ReviewExpansion(defaults: defaults).expanded == [one, two])
        // A repository no longer listed is forgotten.
        expansion.retain([one, UUID()])
        #expect(expansion.expanded == [one])
        #expect(ReviewExpansion(defaults: defaults).expanded == [one])
        // One kept nowhere starts with none open.
        #expect(ReviewExpansion().expanded.isEmpty)
    }
}
