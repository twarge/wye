import Foundation
import GitKit

extension WorkingCopyState {
    /// The selected rows, for the list of changes, which selects several.
    /// Code that sets `selection` alone, to show one file, also makes that
    /// file's row the only one selected here.
    var listSelection: Set<ChangeRowID> {
        get {
            // A folder's row shows no file, so it is selected on its own.
            guard let selection else { return selectedRows.filter { $0.filePath == nil } }
            guard selectedRows.contains(where: { $0.filePath == selection }) else { return [.item(selection)] }
            return settled(selectedRows)
        }
        set {
            selectedRows = newValue
            let files = Set(newValue.compactMap(\.filePath))
            if let selection, files.contains(selection) { return }
            selection = files.sorted().first
        }
    }

    /// The rows as the list has them now: a file's row under Staged is the
    /// file's only row once nothing of it is unstaged, and goes by its path.
    private func settled(_ rows: Set<ChangeRowID>) -> Set<ChangeRowID> {
        guard rows.contains(where: { $0 != .item($0.path) }) else { return rows }
        let onBothSides = Set(entries.lazy.filter { $0.staged != nil && $0.unstaged != nil }.map(\.path))
        return Set(rows.map { row in
            row.filePath.map { onBothSides.contains($0) } == false ? .item(row.path) : row
        })
    }

    /// The selected files, whichever section their rows are in.
    var selectedPaths: Set<String> {
        Set(listSelection.compactMap(\.filePath))
    }

    /// The selected files that have changes to stash, in the list's order.
    var selectedChangedPaths: [String] {
        let selected = selectedPaths
        return entries.filter { selected.contains($0.path) && !$0.isConflicted }.map(\.path)
    }
}

extension RepositoryModel {
    // MARK: Author and signing

    /// The profile picked for the next commit, or this repository's.
    /// `nil` commits as the repository's configuration says.
    var commitProfile: AuthorProfile? {
        AuthorProfiles.shared.chosenProfile(
            forCommit: workingCopy.commitProfile, repository: interface.stored.authorProfile
        )
    }

    /// Who the composer's commit is by, when a profile says; otherwise the
    /// configured identity is used.
    var commitIdentity: GitIdentity? {
        commitProfile?.identity
    }

    /// The name the composer shows after "As".
    var composerIdentity: GitIdentity? {
        commitIdentity ?? workingCopy.identity
    }

    /// Reads who commits are by again, after the identities in Settings
    /// changed: the default one is in git's global configuration, which
    /// nothing watches.
    func refreshIdentity() async {
        workingCopy.identity = await repository.read { $0.identity() }
    }

    /// Whether and how the composer's commit is signed.
    var composerSigningPlan: SigningPlan {
        AuthorProfiles.shared.signingPlan(for: commitProfile, repositorySigns: interface.stored.signsCommits)
    }

    /// Signs the commits this repository makes as its own profile would:
    /// merges, rebases and cherry-picks as much as the composer's. A key that
    /// cannot be read leaves them unsigned; committing says why.
    func updateCommitSigning() {
        let profile = AuthorProfiles.shared.profile(id: interface.stored.authorProfile)
        let plan = AuthorProfiles.shared.signingPlan(for: profile, repositorySigns: interface.stored.signsCommits)
        repository.setCommitSigner(try? SigningKeys.signer(for: plan))
    }

    /// Commits or amends as the composer's profile, signed if it should be,
    /// then goes back to the repository's own profile.
    func commitFromComposer() async {
        do {
            repository.setCommitSigner(try SigningKeys.signer(for: composerSigningPlan))
        } catch {
            report(error)
            return
        }
        let wasCommitting = !workingCopy.isAmending
        await commitOrAmend()
        // The pick was for one commit; once it is made, the next is as before.
        if wasCommitting ? workingCopy.subject.isEmpty : !workingCopy.isAmending {
            workingCopy.commitProfile = nil
        }
        updateCommitSigning()
    }

    // MARK: Stashing part of the changes

    /// Stashes only the changes to some files, as `git stash push -- <paths>`.
    func saveStash(paths: [String], message: String, options: StashOptions) async {
        await perform(.stashSave(includingUntracked: options.contains(.includeUntracked))) {
            try await $0.saveStash(paths: paths, message: message, options: options)
        }
    }

    /// Stashes some of a file's unstaged lines and takes them out of it.
    func saveStash(lines: Set<Int>, of file: FileDiff, message: String) async {
        let options = DiffPreferences.shared.options
        await perform(.stashSave(includingUntracked: false)) {
            try await $0.saveStash(lines: lines, of: file, message: message, options: options)
        }
    }

    // MARK: Patches

    /// What to save as a patch.
    enum PatchScope {
        case all
        case staged
        case files([String])
    }

    /// Writes uncommitted changes as a patch and asks where to save it.
    func savePatch(_ scope: PatchScope) async {
        do {
            let text: String
            let fileName: String
            switch scope {
            case .all:
                text = try await repository.workingCopyPatch()
                fileName = "\(name)-changes.patch"
            case .staged:
                text = try await repository.workingCopyPatch(stagedOnly: true)
                fileName = "\(name)-staged.patch"
            case .files(let paths):
                text = try await repository.workingCopyPatch(paths: paths)
                fileName = paths.count == 1 ? "\(paths[0].splitPath.name).patch" : "\(name)-changes.patch"
            }
            guard !text.isEmpty else { throw EmptyPatchError() }
            history.requests.patchExport = PatchExport(document: PatchDocument(text: text), fileName: fileName)
        } catch {
            report(error)
        }
    }
}

/// There is nothing to write into a patch.
struct EmptyPatchError: LocalizedError {
    var errorDescription: String? { "There are no changes to save as a patch." }
}
