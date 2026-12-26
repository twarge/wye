# Developing Wye

Wye compiles [libgit2](https://libgit2.org) from source so it can work inside
the App Store sandbox without invoking `git`. The SSH transport uses
[SwiftNIO SSH](https://github.com/apple/swift-nio-ssh) with CryptoKit and
Apple’s Security framework for RSA keys.

README.md doubles as the app page on [twarge.com](https://twarge.com/wye/).
See [roadmap.md](roadmap.md) for milestones, [missing-features.md](missing-features.md)
for feature coverage and [app-store.md](app-store.md) for releases.

## Building

Use Xcode 27 or later. Wye runs on macOS 27 and iOS 27 or later.
Clone with submodules to include libgit2. The first build downloads the SSH
dependencies at the versions pinned in `Package.resolved`.

```bash
git clone --recurse-submodules https://github.com/twarge/wye.git
cd wye
make run
```

You can also open `Wye.xcodeproj` and run the Wye scheme on a Mac, iPhone or iPad.

- `make test` runs the tests.
- `make ios` builds for the simulator.
- `make strings` updates the string catalogs from source.

## Screenshots

Give the terminal Screen Recording permission and leave the Mac idle for
about a minute during capture. Run `scripts/screenshots.sh` to recreate the
light and dark README screenshots for Mac, iPhone and iPad. Each run builds
a fresh demo repository.

Run `scripts/screenshots.sh --install` or `make screenshots` to capture and
install AVIF files in `docs/screenshots/`. The script replaces only images
whose content changed.

## What works

### Navigation and history

Open a local folder or clone over HTTPS or SSH. Wye offers to create a
repository in a folder that has none. Wye refreshes when other
tools change the repository. Group, search and sort repositories in the list.
Quick open (⇧⌘O) finds repositories, branches and tags. The full menu bar
and shortcuts also work on iPad. On macOS, ⌘T opens a tab.

The sidebar groups branches into folders and shows ahead/behind counts,
tags, remotes, stashes, submodules, worktrees and the reflog. Pin or archive
branches and check which are stale or merged into the main branch.
Every row has a context menu. On iOS, touch and hold to open it.

The graph loads in pages, labels references and shows each stash against
its base commit. Search by message, author, hash or path. Compare two commits
or branches, inspect diffs, browse files at a commit or follow file history
and blame. Export any commit, branch or tag as a zip.

### Working copy and branches

- Separate folder trees show staged and unstaged changes. Stage or unstage
  files, hunks or individual lines. On Mac, ⌘⌫ confirms a discard. Return leaves it unconfirmed.
- Use a file’s menu to ignore, stop tracking, rename, trash or restore it.
- Compare the working tree, index and `HEAD` across all files. Adjust diff
  context and whitespace handling, or resolve conflicts.
- Commit or amend using templates and recent messages. Stash changes or
  take a snapshot to leave them in place. Create a branch from a stash.
- Pick a revision by name or type it to merge, rebase, cherry-pick, revert
  or reset. Create, rename and delete branches and tags.
- Add, initialize, fetch, synchronize, move or remove submodules. Update
  recursively, change a URL or check out a revision inside a submodule.
  Diffs list the commits a submodule update brings in.
- Add a worktree for an existing branch, a new branch or a commit. Lock,
  move, remove or prune worktrees. Open any worktree or submodule as a repository.

### Remotes

Fetch, pull and push report progress. Pull supports merge, rebase and
fast-forward only, with optional stashing around the pull. Sync pulls then
pushes. Push any commit to any remote and branch name. Prune without
fetching, publish or delete tags and remote branches, or open a remote,
branch or commit on the host’s website to start a pull request.

Wye stores access tokens and SSH keys in the Keychain. For `ssh://` and
`user@host:path` remotes, generate Ed25519, ECDSA or RSA keys in Wye or
import an OpenSSH key file. Wye shows unknown or changed host keys before
connecting. With compatible servers it uses hybrid ML-KEM-768 and X25519
key exchange.

### Repository list

Press ⇧⌘R to return to the list. Expand a row to inspect changed files,
unpushed commits, incoming commits on any tracked branch, failed checks
on active branches and pull requests awaiting review. Pull All (⌥⇧⌘P)
updates every repository and reports failures.

### Drag and drop

| Drag | Destination | Result |
| --- | --- | --- |
| Commit | Branch | Cherry-pick |
| Commit | Branches or Tags heading | Create a branch or tag |
| Commit | Outside the window | Export a patch |
| Files from the working copy or a commit | Outside the window | Export files |
| Patch or other files | Working copy | Apply the patch or add files |
| Repository address | Repository list | Clone |

### System integration

Siri and Shortcuts support pull, push, fetch, commit, check out, stash and
pull all. Wye provides widgets with Fetch and Pull buttons, Lock Screen
widgets, a Fetch All control and notifications with a pull action.
On iOS, transfers continue in the background with progress on the Lock Screen.
On Mac, enable the menu bar item and Finder badges in Settings.

## Layout

| Path | What it is |
| --- | --- |
| `App/` | The app target: an entry point, plists, entitlements and assets. |
| `Sources/GitKit/` | The git engine: a Swift API over libgit2. No interface code. |
| `Sources/WyeUI/` | The whole interface, shared by macOS and iOS. |
| `Sources/WyeShared/` | What the app shares with its extensions: the status files, links and the widgets' intents. |
| `Extensions/` | The widgets, the share and Files extensions on iOS, and the Finder extension on macOS. |
| `Tests/GitKitTests/` | Tests that check GitKit against the command line git. |
| `Vendor/libgit2/` | libgit2, as a git submodule. |
| `Vendor/Clibgit2/` | The build configuration and module map that let Swift Package Manager compile libgit2, and the C half of the SSH transport. |
| `Vendor/ThirdPartyLicenses/` | The licence texts of the Swift packages the app links, copied into the app. |

Keep platform differences in
`Sources/WyeUI/Support/Platform.swift`.

## Licenses

Wye is licensed under the Apache License 2.0. See [LICENSE](../LICENSE).

libgit2 is licensed under the GNU GPL version 2 with a linking exception that
permits linking it into programs under other licenses. It is included as a
submodule, not copied into this repository, and is used unmodified. See
`Vendor/libgit2/COPYING`.

SwiftNIO, SwiftNIO SSH, SwiftNIO Transport Services, Swift Crypto, Swift
Atomics and Swift Collections are Swift packages under the Apache License
2.0. Swift Package Manager fetches them. Their licenses are in
`Vendor/ThirdPartyLicenses/`.
