# Wye

Wye is a free, open-source Git client for Mac, iPad and iPhone. Follow branches through the history graph, stage individual lines and push your commits over HTTPS or SSH.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Wye-macOS-dark.avif">
  <img src="docs/screenshots/Wye-macOS.avif" alt="Wye on macOS: the history graph beside a commit and its diff">
</picture>

Wye reads and writes repositories directly through [libgit2](https://libgit2.org). That lets it run in the App Store sandbox without the `git` command. Wye skips hooks, keeps its own settings and never reads `~/.gitconfig` or `~/.ssh`. Keys and tokens stay in the Keychain.

Requires macOS 27, iPadOS 27 or iOS 27 or later.

## History

- Each branch keeps its lane and color. Click a merge’s dot to collapse the commits it brought in.
- Search by message, author, hash or path. Filter by date, author or branch.
- Browse a commit’s changes or its entire file tree. Follow a file’s history, use blame to trace a line or compare any two commits or branches.
- Read diffs with syntax highlighting for about twenty languages. Compare images side by side, swipe between them or use an onion skin.
- Drag a commit onto a branch to cherry-pick it, or one branch onto another to merge or rebase. Wye asks for confirmation first.
- Read commit notes, follow issue links and browse the reflog.

## Working copy

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Wye-macOS-WorkingCopy-dark.avif">
  <img src="docs/screenshots/Wye-macOS-WorkingCopy.avif" alt="The working copy on macOS: the commit message above the changed files, and a file's unstaged changes">
</picture>

- Stage or discard a file, a hunk or selected lines. Stash everything or just the files or lines you select.
- Amend the last commit or create a fixup for an earlier one.
- The commit editor completes file names, people’s names and issue numbers. Apple Intelligence can draft a message from your changes on device.
- Choose a commit identity and optionally sign with an SSH key. Wye also verifies other people’s SSH signatures.
- Save or apply a patch.
- Press ⌘Z to undo most actions, including commits, merges and discards.

## Branching

- Merge, rebase, cherry-pick, revert or reset. The merge, rebase and pull sheets preview which files will conflict.
- Use interactive rebase to reorder, squash, fix up, reword or drop commits. You can also change an older commit’s message or author.
- Resolve conflicts in a three-way view. Take either side, keep both or edit the result.
- Pin branches you use and archive the rest. Wye marks merged and stale branches.
- Manage submodules and worktrees.

## Remotes

- Fetch, pull and push over HTTPS or SSH. Track progress or cancel a transfer. Wye refuses a force push if the remote branch has moved since your last fetch.
- Generate or import Ed25519, ECDSA or RSA keys. RSA keys must be at least 2048 bits.
- Sign in to GitHub, GitLab, Bitbucket, Gitea or Forgejo to clone or publish repositories. Browse, read, comment on and approve pull requests, or create, check out and merge them.
- Push a tag when you create it or include tags with a later push.
- Schedule background fetches and get a notification when new commits arrive.

## iPad and iPhone

On iPad, the columns match the Mac layout. Touch and hold to open a context menu. On iPhone, the columns stack into a series of screens.

<div style="display:flex; flex-wrap:wrap; gap:1em; justify-content:center; margin:1.5em 0;">
  <div style="flex:1 1 16em; max-width:24em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Wye-iPad-dark.avif">
      <img src="docs/screenshots/Wye-iPad.avif" alt="Wye on iPad: the history graph and a commit's diff">
    </picture>
  </div>
  <div style="flex:1 1 16em; max-width:24em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Wye-iPad-WorkingCopy-dark.avif">
      <img src="docs/screenshots/Wye-iPad-WorkingCopy.avif" alt="The working copy on iPad">
    </picture>
  </div>
</div>

<div style="display:flex; flex-wrap:wrap; gap:1em; justify-content:center; margin:1.5em 0;">
  <div style="flex:1 1 12em; max-width:16em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Wye-iPhone-dark.avif">
      <img src="docs/screenshots/Wye-iPhone.avif" alt="The history graph on iPhone, with branches merging into main">
    </picture>
  </div>
  <div style="flex:1 1 12em; max-width:16em;">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/Wye-iPhone-Diff-dark.avif">
      <img src="docs/screenshots/Wye-iPhone-Diff.avif" alt="A file's unstaged changes on iPhone, syntax colored">
    </picture>
  </div>
</div>

Wye is also a location in the Files app. Each repository is a folder that other apps can open and edit in place, with `.git` hidden from them.

## Around the system

- **Quick open** (⇧⌘O) for a repository, branch, tag or command
- **Tabs and windows** on the Mac, with back and forward
- **Watched folders**, which update the repository list as you add or remove repositories
- **Siri and Shortcuts** can pull, push, fetch, commit, check out, stash and report repository status.
- **Widgets** show repository status and unpushed work. The Fetch All control fetches every repository.
- **Finder badges** mark changed files. Both the badges and the menu bar item are off by default.
- **Clone links** let you share an address with Wye or open a `wye://clone` link.

## Not there yet

- Git LFS
- Signing with GPG, or verifying other people's GPG signatures
- Inline comments on pull requests
- Languages other than English

## Support

Wye is licensed under Apache 2.0. Report bugs and discuss issues on [GitHub](https://github.com/twarge/wye/issues). To build Wye or work on it, see [docs/development.md](https://github.com/twarge/wye/blob/main/docs/development.md).
