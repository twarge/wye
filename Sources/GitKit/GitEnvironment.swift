import Clibgit2
import Foundation
import Synchronization

/// Process-wide libgit2 setup.
public enum GitEnvironment {
    private static let globalConfigurationDirectory = Mutex<URL?>(nil)

    private static let initialized: Bool = {
        git_libgit2_init()
        // A repository is opened because the user picked it. Being owned by
        // another user (an external volume, a file provider) is no reason to
        // refuse it.
        _ = clibgit2_set_owner_validation(0)
        // libgit2 is built without SSH; the transport is GitKit's own.
        SSHTransport.register()
        return true
    }()

    static func ensureInitialized() {
        _ = initialized
    }

    /// The version of the linked libgit2, such as `1.9.7`.
    public static var libgit2Version: String {
        ensureInitialized()
        var major: Int32 = 0, minor: Int32 = 0, revision: Int32 = 0
        git_libgit2_version(&major, &minor, &revision)
        return "\(major).\(minor).\(revision)"
    }

    /// Points libgit2 at the directory holding the app's own global
    /// `.gitconfig`. A sandboxed app cannot read the one in the user's home.
    ///
    /// The directory holds the app's global ignore file too, `ignore`,
    /// whose rules apply in every repository: libgit2 reads it as git reads
    /// `~/.config/git/ignore`, while `core.excludesFile` names no other.
    /// It is created here when there is none, with `defaultIgnoreRules`: a
    /// repository only reads one that exists when it is opened, and a file
    /// the user has emptied is not filled again.
    public static func useGlobalConfiguration(in directory: URL) throws {
        ensureInitialized()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try check(clibgit2_set_search_path(GIT_CONFIG_LEVEL_GLOBAL.rawValue, directory.path))
        try check(clibgit2_set_search_path(GIT_CONFIG_LEVEL_XDG.rawValue, directory.path))
        let ignore = directory.appending(path: globalIgnoreFileName)
        if !FileManager.default.fileExists(atPath: ignore.path) {
            try IgnoreFileStore.write(defaultIgnoreRules, to: ignore)
        }
        globalConfigurationDirectory.withLock { $0 = directory }
    }

    /// The name libgit2 looks for in the directory: git's own, for the
    /// file in `~/.config/git`.
    static let globalIgnoreFileName = "ignore"

    /// The rules a new global ignore file starts with: on a Mac, the
    /// Finder's `.DS_Store`, which it leaves in any folder it has shown.
    public static var defaultIgnoreRules: [String] {
        #if os(macOS)
        [".DS_Store"]
        #else
        []
        #endif
    }

    /// The app's global ignore file; `nil` until `useGlobalConfiguration`
    /// has said where the app keeps its configuration.
    public static var globalIgnoreFile: URL? {
        globalConfigurationDirectory.withLock { $0 }?.appending(path: globalIgnoreFileName)
    }

    /// The rules of the global ignore file, in order.
    public static func globalIgnorePatterns() throws -> [String] {
        try IgnoreFileStore.patterns(at: requireGlobalIgnoreFile())
    }

    /// Adds rules to the global ignore file; one it has is not added again.
    public static func addGlobalIgnorePatterns(_ patterns: [String]) throws {
        try IgnoreFileStore.add(patterns, to: requireGlobalIgnoreFile())
    }

    /// Removes rules from the global ignore file.
    public static func removeGlobalIgnorePatterns(_ patterns: Set<String>) throws {
        try IgnoreFileStore.remove(patterns, from: requireGlobalIgnoreFile())
    }

    static func requireGlobalIgnoreFile() throws -> URL {
        guard let url = globalIgnoreFile else {
            throw GitError(code: GIT_ENOTFOUND.rawValue, message: "There is no global ignore file.")
        }
        return url
    }

    /// The author identity from the global configuration, if one is set.
    public static func globalIdentity() -> GitIdentity? {
        ensureInitialized()
        var configuration: OpaquePointer?
        guard git_config_open_default(&configuration) == 0 else { return nil }
        defer { git_config_free(configuration) }
        guard let name = string(for: "user.name", in: configuration),
              let email = string(for: "user.email", in: configuration) else { return nil }
        return GitIdentity(name: name, email: email)
    }

    /// Writes the author identity to the global configuration.
    public static func setGlobalIdentity(_ identity: GitIdentity) throws {
        ensureInitialized()
        let directory = globalConfigurationDirectory.withLock { $0 }
            ?? URL.homeDirectory
        var configuration: OpaquePointer?
        try check(git_config_open_ondisk(&configuration, directory.appending(path: ".gitconfig").path))
        defer { git_config_free(configuration) }
        try check(git_config_set_string(configuration, "user.name", identity.name))
        try check(git_config_set_string(configuration, "user.email", identity.email))
    }

    static func string(for key: String, in configuration: OpaquePointer?) -> String? {
        var buffer = git_buf()
        defer { git_buf_dispose(&buffer) }
        guard git_config_get_string_buf(&buffer, configuration, key) == 0, let pointer = buffer.ptr else {
            return nil
        }
        let value = String(cString: pointer)
        return value.isEmpty ? nil : value
    }
}

/// The name and email recorded as the author of new commits.
public struct GitIdentity: Hashable, Sendable {
    public var name: String
    public var email: String

    public init(name: String, email: String) {
        self.name = name
        self.email = email
    }
}
