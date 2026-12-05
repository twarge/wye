import Foundation
import Testing
@testable import GitKit

/// The app's global ignore file: its rules apply in every repository.
@Suite struct GlobalIgnoreTests {
    @Test func anIgnoreFileKeepsItsCommentsAndAddsARuleOnce() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "GitKitTests-\(UUID().uuidString)/ignore")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(IgnoreFileStore.patterns(at: url).isEmpty)
        try IgnoreFileStore.write(["# Finder", ".DS_Store", ""], to: url)
        try IgnoreFileStore.add(["*.swp", ".DS_Store", "  "], to: url)
        #expect(IgnoreFileStore.patterns(at: url) == [".DS_Store", "*.swp"])
        try IgnoreFileStore.remove([".DS_Store"], from: url)
        #expect(IgnoreFileStore.lines(at: url) == ["# Finder", "", "*.swp"])
    }

    /// One test for all that sets the place libgit2 looks in, which is the
    /// process's: nothing else in the tests reads the global file.
    @Test func theGlobalFileStartsWithTheDefaultsAndItsRulesApplyInARepository() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "GitKitTests-global-\(UUID().uuidString)", directoryHint: .isDirectory)
        try GitEnvironment.useGlobalConfiguration(in: directory)
        #expect(try GitEnvironment.globalIgnorePatterns() == GitEnvironment.defaultIgnoreRules)
        #if os(macOS)
        #expect(GitEnvironment.defaultIgnoreRules == [".DS_Store"])
        #endif

        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try fixture.commit("a.txt", "one\n", message: "First")
        let repository = try fixture.open()
        #expect(try await repository.isIgnored("notes.wye-global-test") == false)
        try await repository.addIgnorePatterns(["*.wye-global-test"], to: .global)
        #expect(try await repository.ignorePatterns(in: .global) == GitEnvironment.defaultIgnoreRules + ["*.wye-global-test"])
        // A repository opened after the rule was written reads it.
        let reopened = try fixture.open()
        #expect(try await reopened.isIgnored("notes.wye-global-test"))
        #expect(try await reopened.isIgnored("folder/other.wye-global-test"))
        #if os(macOS)
        #expect(try await reopened.isIgnored("folder/.DS_Store"))
        #endif
        // And so does the one that was open, which reads the file again.
        #expect(try await repository.isIgnored("notes.wye-global-test"))

        // An identity set while a repository is open is read by it, though
        // there was no global configuration when it was opened.
        try fixture.git("config", "--unset", "user.name")
        try fixture.git("config", "--unset", "user.email")
        let unnamed = try fixture.open()
        #expect(try await unnamed.read { $0.identity() } == nil)
        let identity = GitIdentity(name: "Global Author", email: "global@example.com")
        try GitEnvironment.setGlobalIdentity(identity)
        #expect(try await unnamed.read { $0.identity() } == identity)

        // A file the user emptied is not filled again.
        try GitEnvironment.removeGlobalIgnorePatterns(Set(try GitEnvironment.globalIgnorePatterns()))
        try GitEnvironment.useGlobalConfiguration(in: directory)
        #expect(try GitEnvironment.globalIgnorePatterns().isEmpty)
    }
}
