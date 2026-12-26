import Foundation
import GitKit
import Testing
@testable import WyeUI

/// A folder with no repository in it, handed to a window: set aside for the
/// window to ask about, and made a repository once the user says so.
@MainActor
@Suite struct NewRepositoryOfferTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "WyeUITests-\(UUID().uuidString)")
    var storage: URL { folder.appending(path: "Repositories.json") }
    var documents: URL { folder.appending(path: "Documents") }

    init() throws {
        try FileManager.default.createDirectory(at: folder.appending(path: "Documents"), withIntermediateDirectories: true)
    }

    /// A folder with a file in it and no repository.
    private func makeFolder(_ name: String) throws -> URL {
        let url = folder.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("kept\n".utf8).write(to: url.appending(path: "notes.txt"))
        return url
    }

    @Test func aPlainFolderIsAskedAboutAndAFileIsRefused() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = RepositoryLibrary(storage: storage, documents: documents)
        let actions = WindowActions()
        let notes = try makeFolder("notes")

        #expect(actions.add([notes], to: library).isEmpty)
        #expect(actions.newRepositoryOffer == NewRepositoryOffer(folders: [notes], opens: true))
        #expect(actions.notices.notices.isEmpty)
        #expect(library.bookmarks.isEmpty)
        // Nothing is created until the user says so.
        #expect(!Repository.exists(at: notes))

        // A file is no place for a repository.
        actions.newRepositoryOffer = nil
        actions.add([notes.appending(path: "notes.txt")], to: library)
        #expect(actions.newRepositoryOffer == nil)
        #expect(actions.notices.notices.map(\.title) == ["Couldn’t Add Repository"])
    }

    @Test func repositoriesAmongTheFoldersAreAddedAndTheRestAskedAbout() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = RepositoryLibrary(storage: storage, documents: documents)
        let actions = WindowActions()
        let alpha = folder.appending(path: "alpha", directoryHint: .isDirectory)
        _ = try Repository.create(at: alpha)
        let notes = try makeFolder("notes")
        let drafts = try makeFolder("drafts")
        let work = library.createGroup(named: "Work")

        // Dropped on a group: nothing opens, and what is added goes in it.
        let added = actions.add([notes, alpha, drafts], to: library, opening: false, group: work.id)
        #expect(added.map(\.name) == ["alpha"])
        #expect(library.bookmarks.map(\.groupID) == [work.id])
        #expect(actions.newRepositoryOffer == NewRepositoryOffer(folders: [notes, drafts], opens: false, group: work.id))
        #expect(actions.notices.notices.isEmpty)
    }

    @Test func creatingLeavesTheFilesUncommittedAndOpensTheRepository() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = RepositoryLibrary(storage: storage, documents: documents)
        let actions = WindowActions()
        var opened: [String] = []
        actions.open = { opened.append($0.name) }
        let notes = try makeFolder("notes")
        actions.add([notes], to: library)
        let offer = try #require(actions.newRepositoryOffer)
        // The question goes as it is answered.
        actions.newRepositoryOffer = nil

        await actions.create(offer, in: library)
        #expect(library.bookmarks.map(\.name) == ["notes"])
        #expect(opened == ["notes"])
        #expect(actions.notices.notices.isEmpty)

        let repository = try Repository(at: notes)
        #expect(try await repository.head() == .unborn(name: "refs/heads/\(NewRepositoryPreferences.defaultBranch)"))
        #expect(try await repository.status().map(\.path) == ["notes.txt"])
        #expect(try String(contentsOf: notes.appending(path: "notes.txt"), encoding: .utf8) == "kept\n")

        // Handed over again, it is the repository already listed.
        #expect(actions.add([notes], to: library).map(\.id) == library.bookmarks.map(\.id))
        #expect(actions.newRepositoryOffer == nil)
    }

    @Test func createdRepositoriesGoInTheGroupTheirFoldersWereDroppedOn() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = RepositoryLibrary(storage: storage, documents: documents)
        let actions = WindowActions()
        var opened: [String] = []
        actions.open = { opened.append($0.name) }
        let work = library.createGroup(named: "Work")
        let folders = [try makeFolder("notes"), try makeFolder("drafts")]

        await actions.create(NewRepositoryOffer(folders: folders, opens: false, group: work.id), in: library)
        #expect(library.bookmarks.map(\.name) == ["drafts", "notes"])
        #expect(library.bookmarks.allSatisfy { $0.groupID == work.id })
        #expect(opened.isEmpty)
    }

    @Test func aRepositoryMadeThereMeanwhileIsAddedAsItIs() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = RepositoryLibrary(storage: storage, documents: documents)
        let actions = WindowActions()
        let notes = try makeFolder("notes")
        actions.add([notes], to: library)
        let offer = try #require(actions.newRepositoryOffer)
        // Something else gets there first, on a branch of its own choosing.
        _ = try await Repository.create(at: notes, options: NewRepositoryOptions(initialBranch: "theirs"))

        await actions.create(offer, in: library)
        #expect(library.bookmarks.map(\.name) == ["notes"])
        #expect(actions.notices.notices.isEmpty)
        #expect(try await Repository(at: notes).head() == .unborn(name: "refs/heads/theirs"))
    }

    @Test func aFolderThatCannotHoldARepositoryIsReportedAndTheOthersAreCreated() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = RepositoryLibrary(storage: storage, documents: documents)
        let actions = WindowActions()
        let gone = folder.appending(path: "gone/deeper", directoryHint: .isDirectory)
        // Where the folder should be there is a file.
        try Data().write(to: folder.appending(path: "gone"))
        let notes = try makeFolder("notes")

        await actions.create(NewRepositoryOffer(folders: [gone, notes], opens: false), in: library)
        #expect(library.bookmarks.map(\.name) == ["notes"])
        #expect(actions.notices.notices.map(\.title) == ["Couldn’t Create Repository"])
    }

    @Test func theQuestionNamesTheFolders() {
        let one = NewRepositoryOffer(folders: [URL(filePath: "/tmp/notes/")])
        #expect(one.title == "Create a Repository in “notes”?")
        #expect(one.message.hasPrefix("“notes” is not a git repository."))
        #expect(one.button == "Create Repository")

        let two = NewRepositoryOffer(folders: [URL(filePath: "/tmp/notes/"), URL(filePath: "/tmp/drafts/")])
        #expect(two.title == "Create Repositories in 2 Folders?")
        #expect(two.message.hasPrefix("“notes” and “drafts” are not git repositories."))
        #expect(two.button == "Create Repositories")

        // More than a few are counted, not named.
        let many = NewRepositoryOffer(folders: (1...5).map { URL(filePath: "/tmp/folder \($0)/") })
        #expect(many.title == "Create Repositories in 5 Folders?")
        #expect(many.message.hasPrefix("5 folders are not git repositories."))
    }
}
