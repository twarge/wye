# Roadmap

Check off each item when it lands on `main`. Items follow the planned order roughly.

## Remotes

- [x] Fetch, pull and push over HTTPS, with progress and cancellation.
- [x] Credentials: personal access tokens stored in the Keychain.
- [x] Support `ssh://` and `user@host:path` remotes. Generate or import Ed25519,
      ECDSA and RSA keys, store them in the Keychain and check host keys
      against Wye’s known hosts.
- [x] Clone into Documents on iOS or a chosen folder on macOS. On Mac, start
      in a watched folder or the folder selected in Settings.
- [x] Add, rename and remove remotes; track a remote branch on checkout.
- [x] Pull by merge, rebase or fast-forward only, with autostash; sync;
      push to any remote and name; fetch options; relative remote URLs.
- [x] Delete and rename remote branches; open remotes, branches and commits on the web.
- [x] Prune a remote without fetching; push any commit to a chosen remote branch;
      open the hosting service's page for a new pull request.
- [ ] Hosting accounts (pull requests, repository lists).

### SSH transport

Wye registers a Swift transport with libgit2, which builds without SSH.
The copy of swift-nio-ssh in `Vendor/swift-nio-ssh` uses CryptoKit and adds
three features beyond upstream support at the time of integration.

- RSA uses the Security framework. Keys must be at least 2048 bits and
  signatures must use `rsa-sha2-256` or `rsa-sha2-512`.
- After public-key authentication, Wye accepts a keyboard-interactive step
  with no prompts. If the server asks a question, login fails and the error
  includes the question.
- With compatible servers, Wye negotiates CryptoKit’s hybrid ML-KEM-768
  and X25519 key exchange (`mlkem768x25519-sha256`).

## Working copy

- [x] Stage and unstage single hunks and lines.
- [x] Discard changes, with confirmation.
- [x] Amend the last commit.
- [x] Commit templates, subject length marker and recent messages.
- [x] Stash: save, apply, pop and drop; snapshots that keep the changes in place;
      a branch from a stash; a stash as a patch.
- [x] Resolve merge conflicts.
- [x] Refresh automatically when files change on disk.
- [ ] Image diffs; syntax colouring; side-by-side diffs.
- [x] Ignore files from their menu, edit the ignore rules; stop tracking and
      assume unchanged.
- [x] Folder tree, sorting and filtering of the changed files; file actions
      (open, Quick Look, reveal, rename, Trash, restore from a commit).
- [x] Diff options: context lines, ignoring whitespace, invisible characters,
      tab width, folding large commits.
- [ ] Git LFS.

## History

- [x] Search by message, author, hash and path.
- [x] File history and blame.
- [x] Browse the tree at a commit.
- [x] Compare two commits or branches.
- [x] Reflog.
- [x] Show diffs of a merge against each parent.
- [x] View options: graph, first parent only, date or topological order, grouping, row size.
- [x] Act on several commits; save a commit as a patch and apply a patch file.
- [x] Export the files of a commit, branch or tag as a zip.
- [x] Compare the working tree, the index and `HEAD` as a whole.
- [x] Edit the last commit's message.

## Branching

- [x] Merge, rebase, cherry-pick and revert.
- [ ] Interactive rebase: reorder, squash, reword, drop.
- [x] Rename and delete branches; create and delete tags.
- [x] Publish tags.
- [x] Reset to a commit.
- [x] Group branches by folder in the sidebar.
- [x] Pin and archive branches. Optionally archive them after a delay.
      Mark merged and stale branches.
- [x] Pick any revision for checkout, reset, merge or rebase.
- [x] Complete context menus for commits, the working copy, branches, remotes,
      remote branches, tags, stashes, submodules and worktrees, on macOS and iOS.
- [x] Submodules: update, add, remove. Worktrees: add, remove, open.
- [x] Undo and redo for the operations above, and for staging, stashes and discards.

## App

- [ ] App icon.
- [ ] Localisation. Run `make strings` to update the catalogs. Translations
      and catalog lookups for intent replies and plural counts are pending.
- [x] Repository groups and search in the repository list.
- [x] Quick open; a full menu bar and keyboard shortcuts on macOS.
- [ ] Commit signing.
- [ ] App Store submission: privacy manifest, screenshots, review notes.

## Known limits

- Hooks do not run. A sandboxed app cannot run a repository's scripts.
- The user's own `~/.gitconfig` and SSH keys are outside the sandbox, so Wye
  keeps its own configuration, keys and known hosts. An existing key can be
  imported from its file.
- iOS lacks a recursive file watcher. Wye detects Git state changes and
  watches the top two levels of the working tree. Refresh or return to Wye
  to see deeper changes and in-place rewrites.
- Large histories load slowly because Wye sorts all commits before the first page is shown.
