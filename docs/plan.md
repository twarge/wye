# Plan

This is the original implementation plan. Track milestones in
[roadmap.md](roadmap.md). Some implementation choices changed during development.

## Ground rules

- **Share the SwiftUI views** across macOS and iOS. Isolate platform checks
  in `Sources/WyeUI/Support/Platform.swift` so views stay free of scattered `#if` blocks.
- **Keep libgit2 behind GitKit.** Expose repository operations as methods on
  the `Repository` actor and return `Sendable` values. Keep UI code out of
  `GitKit` and never import `Clibgit2` in `WyeUI`.
- **Stay inside the App Store sandbox** on both platforms. Skip hooks and
  the Git CLI. Store secrets in the Keychain and leave `~/.gitconfig` and `~/.ssh` alone.
- **Initialize before calling libgit2.** Any GitKit entry point that is not a
  method of an open `Repository` calls `GitEnvironment.ensureInitialized()`
  first. Calling libgit2 before that corrupts the calling thread.
- **Test against Git.** For each engine feature, build a fixture with the
  Git CLI in `Tests/GitKitTests` and compare GitKit’s result with Git’s.
  `swift test` must pass.
- **Confirm destructive actions.** Explain what the user will lose before
  discarding changes, running `reset --hard`, force pushing, deleting an
  unmerged branch or dropping a stash.
- **Errors are shown, never swallowed.** Operations go through
  `RepositoryModel.perform`, which shows the error and refreshes.
- **Style.** Swift 6 language mode, no warnings. `@Observable` models on the
  main actor, small views, comments that say why. Match the code that is there.

## 1. Remotes

Implement remote operations in `Repository+Remotes.swift`.

- **Fetch** one remote or all remotes and prune deleted branches. Stream
  received and total object counts and bytes through an `AsyncStream`.
  Support cancellation.
- **Pull** fetches first. Fast-forward if possible, otherwise merge or
  rebase according to the setting. If a merge conflicts, keep the repository
  in the merging state so the user can resolve it in the working copy.
- **Push** targets the current branch’s upstream. Set it on the first push
  ("publish"). Require separate confirmation for force pushes. Use
  force-with-lease to reject a push if the remote moved since the last fetch.
- **Clone** a URL into a chosen folder on macOS or Wye’s location in Files
  on iOS. Show progress and open the clone when the transfer finishes.
- **Credentials.** Answer libgit2’s callback with the host’s HTTPS username
  and personal access token from the Keychain. On failure, prompt again and
  offer to save the credentials. The original SSH plan called for building
  libssh2 and a crypto library from source. Wye now uses SwiftNIO SSH and
  stores keys in the Keychain.
- **Remote management.** Support adding, renaming and removing remotes and
  editing URLs. Checking out a remote branch creates a local tracking branch.

Put Fetch, Pull and Push in the repository toolbar with ahead/behind badges.
Show the active operation and a cancel button. Open the Clone sheet from
the repository list, prompt for credentials as needed and list saved hosts
under Accounts in Settings.

## 2. Working copy

- **Hunk and line staging.** The diff view gets a stage/unstage control on
  each hunk, and line selection to stage only some lines. The engine builds a
  patch for the selection and applies it to the index
  (`git_apply` with the index as the location).
- **Discard** a file, a hunk or everything, with confirmation. Untracked files
  go to the Trash where the platform has one.
- **Amend** the last commit: a toggle in the composer that loads the previous
  message and replaces the commit.
- **Stash.** Save (with message, optionally including untracked files, or
  keeping the index), apply, pop and drop. The Stashes list gets these as
  swipe and context actions.
- **Conflicts.** Conflicted files are grouped at the top with "use ours",
  "use theirs" and "mark resolved". A banner shows the operation under way
  (merge, rebase, cherry-pick, revert) with Continue and Abort.
- **Commit message help.** A soft limit marker on the subject, and the
  previous messages as history.
- Later: image diffs, syntax colouring, side-by-side diffs, ignore editing,
  LFS.

## 3. Branching

Add `Repository+Merge.swift` and extend `Repository+Branches.swift`.

- **Merge** a branch into the current one: fast-forward, merge commit, or
  squash, chosen in a sheet. Conflicts hand over to the working copy.
- **Rebase** the current branch onto another, stopping on conflicts with
  Continue, Skip and Abort. Interactive rebase (reorder, squash, reword, drop)
  comes after plain rebase works.
- **Cherry-pick** and **revert** one or more commits from the history.
- **Reset** the current branch to a commit: soft, mixed or hard, hard confirmed.
- **Branches.** Rename, delete (refusing an unmerged branch unless forced and
  confirmed), set or clear upstream. **Tags.** Create lightweight or annotated
  at a commit, delete.
- **Checkout** a commit (detached) or a tag.
- **Sidebar.** Branch names with slashes group into folders. Context menus on
  branches, tags and remote branches carry these actions; so does a context
  menu on commits in the history.
- Later: submodule and worktree actions, undo.

## 4. History

- **Search** the history by message, author, hash and changed path, from a
  search field on the history list. Results keep the list's order.
- **File history.** The commits that touched a path, following renames.
- **Blame.** A file with each line's commit, author and date; selecting a line
  shows that commit.
- **Tree.** Browse the files at a commit and view one; the commit detail gets
  a Changes / Files switch.
- **Compare** two commits or branches: commits unique to each side and the diff.
- **Reflog** for `HEAD` and for a branch, as a sidebar entry.
- **Merge commits** show the diff against each parent.

## 5. App

- Notice changes on disk and refresh without being asked.
- App icon.
- Localisation with string catalogs.
- A full menu bar and keyboard shortcuts on macOS; quick open.
- Repository groups and search in the repository list.
- Commit signing.
- App Store submission: privacy manifest, screenshots, review notes.

## How the work is divided

Work on areas 1–4 in parallel in one checkout. Give each area its own
`Repository+<Area>.swift`, `RepositoryModel+<Area>.swift` and view folder.

Keep shared edits small and additive, such as a stored property, toolbar
item or modifier. Reread the file immediately before editing. Leave
formatting and structure intact. This applies to `RepositoryModel.swift`,
`Models.swift`, `Package.swift` and the views below.

| Area | Owner of larger changes to |
| --- | --- |
| Branching | `SidebarView.swift` |
| History | `HistoryView.swift`, `CommitDetailView.swift` |
| Working copy | `WorkingCopyView.swift`, `StashListView.swift`, `FileDiffView.swift` |
| Remotes | Toolbar in `RepositoryView.swift`, repository list and Settings |

Use `swift build --scratch-path .build/<area>` to avoid build collisions.
If another area’s file fails to compile mid-edit, wait and rebuild. Leave
the fix to its owner. Do not commit, switch branches or edit `Vendor/libgit2`.

Area 5 follows once these are in, since it touches every file.
