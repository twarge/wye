import Clibgit2
import Foundation

extension Repository {
    /// Throws away the unstaged changes to each path: a tracked file returns
    /// to its staged version, and an untracked file is removed. Staged
    /// changes are kept.
    ///
    /// A submodule returns to the commit the index records for it, as
    /// `git submodule update --force` leaves it: checked out detached
    /// unless a branch there is already at that commit, with its own
    /// changes and untracked files thrown away too, and the same done to
    /// the submodules inside it. Its branches are left where they are, so
    /// commits made on one are kept. A submodule that is not cloned here
    /// has nothing to discard, and once the rest are done is reported.
    public func discardChanges(in paths: [String], untracked: UntrackedRemoval = .trash) throws {
        try Self.discardChanges(in: paths, of: pointer, untracked: untracked)
    }

    /// Throws away every unstaged change in the working copy, including
    /// untracked files. Conflicted files are left for resolving.
    public func discardAllChanges(untracked: UntrackedRemoval = .trash) throws {
        let paths = try status().filter { $0.unstaged != nil && !$0.isConflicted }.map(\.path)
        try discardChanges(in: paths, untracked: untracked)
    }

    /// The work of `discardChanges(in:untracked:)`, on any repository, so
    /// that a submodule's changes are discarded the same way.
    private static func discardChanges(
        in paths: [String], of repository: OpaquePointer?, untracked: UntrackedRemoval
    ) throws {
        guard !paths.isEmpty else { return }
        guard let workingDirectory = git_repository_workdir(repository).map({ String(cString: $0) }) else {
            throw RepositoryError.noWorkingDirectory
        }

        var tracked: [String] = []
        var untrackedPaths: [String] = []
        var submodules: [String] = []
        let changed = GIT_STATUS_WT_MODIFIED.rawValue | GIT_STATUS_WT_DELETED.rawValue
            | GIT_STATUS_WT_TYPECHANGE.rawValue | GIT_STATUS_WT_RENAMED.rawValue
        for path in paths {
            var flags: UInt32 = 0
            let code = git_status_file(&flags, repository, path)
            // A path git no longer knows about has nothing left to discard.
            if code == GIT_ENOTFOUND.rawValue { continue }
            try check(code)
            if flags & GIT_STATUS_CONFLICTED.rawValue != 0 {
                throw WorkingCopyError.conflicted(path: path)
            }
            if flags & GIT_STATUS_WT_NEW.rawValue != 0 {
                untrackedPaths.append(path)
            } else if flags & changed != 0 {
                // Checking out the index leaves a submodule's folder alone.
                if isSubmodule(path, in: repository) {
                    submodules.append(path)
                } else {
                    tracked.append(path)
                }
            }
        }

        if !tracked.isEmpty {
            var index: OpaquePointer?
            try check(git_repository_index(&index, repository))
            defer { git_index_free(index) }
            try check(git_index_read(index, 0))

            var options = git_checkout_options()
            try check(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)))
            options.checkout_strategy = GIT_CHECKOUT_FORCE.rawValue | GIT_CHECKOUT_DISABLE_PATHSPEC_MATCH.rawValue
            try withStringArray(tracked) { paths in
                options.paths = paths
                _ = try check(git_checkout_index(repository, index, &options))
            }
        }

        let root = URL(filePath: workingDirectory, directoryHint: .isDirectory).standardizedFileURL
        for path in untrackedPaths {
            let file = root.appending(path: path)
            try remove(file, untracked)
            removeEmptyFolders(above: file, upTo: root)
        }

        var notCloned: String?
        for path in submodules where try !restoreSubmodule(at: path, in: repository, untracked: untracked) {
            notCloned = notCloned ?? path
        }
        if let notCloned { throw SubmoduleError.notCloned(notCloned) }
    }

    private static func isSubmodule(_ path: String, in repository: OpaquePointer?) -> Bool {
        var submodule: OpaquePointer?
        guard git_submodule_lookup(&submodule, repository, path) == 0 else { return false }
        git_submodule_free(submodule)
        return true
    }

    /// Puts a submodule back at the commit the superproject's index records
    /// for it, throwing away what is changed inside it. Returns `false`
    /// when it is not cloned here, so there is nothing to put back.
    private static func restoreSubmodule(
        at path: String, in repository: OpaquePointer?, untracked: UntrackedRemoval
    ) throws -> Bool {
        var submodule: OpaquePointer?
        try check(git_submodule_lookup(&submodule, repository, path))
        defer { git_submodule_free(submodule) }
        // Staged for removal, it has no commit to return to.
        guard let recorded = git_submodule_index_id(submodule)?.pointee else { return true }

        var inner: OpaquePointer?
        guard git_submodule_open(&inner, submodule) == 0 else { return false }
        defer { git_repository_free(inner) }

        do {
            var commit: OpaquePointer?
            var id = recorded
            try check(git_object_lookup(&commit, inner, &id, GIT_OBJECT_COMMIT))
            defer { git_object_free(commit) }

            // Detach first, unless HEAD is there already, so that the reset
            // moves no branch: commits made on one stay on it.
            var head = git_oid()
            if git_reference_name_to_id(&head, inner, "HEAD") != 0 || git_oid_equal(&head, &id) == 0 {
                try check(git_repository_set_head_detached(inner, &id))
            }
            var options = git_checkout_options()
            try check(git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)))
            options.checkout_strategy = GIT_CHECKOUT_FORCE.rawValue
            try check(git_reset(inner, commit, GIT_RESET_HARD, &options))

            // What the reset leaves: untracked files, and submodules inside
            // at commits of their own.
            try discardChanges(in: unstagedPaths(in: inner), of: inner, untracked: untracked)
        } catch WorkingCopyError.conflicted(let inside) {
            throw WorkingCopyError.conflicted(path: path + "/" + inside)
        } catch SubmoduleError.notCloned(let inside) {
            throw SubmoduleError.notCloned(path + "/" + inside)
        }
        return true
    }

    /// Every path with a change in the working tree, untracked files listed
    /// one by one, and conflicted ones left out.
    private static func unstagedPaths(in repository: OpaquePointer?) throws -> [String] {
        var options = git_status_options()
        try check(git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)))
        options.show = GIT_STATUS_SHOW_WORKDIR_ONLY
        options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED.rawValue | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS.rawValue
        var list: OpaquePointer?
        try check(git_status_list_new(&list, repository, &options))
        defer { git_status_list_free(list) }
        return (0..<git_status_list_entrycount(list)).compactMap { index in
            guard let entry = git_status_byindex(list, index)?.pointee,
                  entry.status.rawValue & GIT_STATUS_CONFLICTED.rawValue == 0,
                  let delta = entry.index_to_workdir?.pointee else { return nil }
            return (delta.new_file.path ?? delta.old_file.path).map { String(cString: $0) }
        }
    }

    private static func remove(_ file: URL, _ removal: UntrackedRemoval) throws {
        if removal == .trash, (try? FileManager.default.trashItem(at: file, resultingItemURL: nil)) != nil {
            return
        }
        try FileManager.default.removeItem(at: file)
    }

    /// git does not track folders, so an untracked file's folder is gone from
    /// git's view once the file is. Removing it too leaves no empty husk.
    private static func removeEmptyFolders(above file: URL, upTo root: URL) {
        var folder = file.deletingLastPathComponent().standardizedFileURL
        while folder.path.count > root.path.count, folder.path.hasPrefix(root.path) {
            guard let contents = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
                  contents.isEmpty,
                  (try? FileManager.default.removeItem(at: folder)) != nil else { return }
            folder = folder.deletingLastPathComponent().standardizedFileURL
        }
    }
}
