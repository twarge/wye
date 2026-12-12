# Developing Wye

README.md is Wye's page on [twarge.com](https://twarge.com/wye/), for people
who use the app. This file is for working on it: what it is built on, what it
does in detail, how to build it, and where things are.

Wye is built for the App Store, so it runs in the sandbox and does not use
the `git` command line tool. Everything goes through
[libgit2](https://libgit2.org), compiled from source into the app. SSH
connections are made in Swift with
[SwiftNIO SSH](https://github.com/apple/swift-nio-ssh), on CryptoKit and,
for RSA keys, the Security framework.

## What works

- **Repositories:** open one from any folder, or clone one over HTTPS or SSH.
- **Sidebar:** branches grouped into folders, tags, remotes, stashes,
  submodules, worktrees and the reflog, with ahead/behind counts; branches
  can be pinned to the top or archived out of the way, and are marked when
  merged into the main branch or stale. Every row has a full context menu,
  on iOS by a long press.
- **History:** a commit graph with reference badges, read a page at a time,
  with each stash on the commit it was made on;
  search by message, author, hash or path; compare two commits or branches;
  export a commit's, branch's or tag's files as a zip.
- **Commit detail:** the changes as diffs, or the files at that commit; file
  history and blame.
- **Working copy:** stage and unstage files, hunks or single lines; discard,
  where on the Mac ⌘⌫ answers the question and Return does not;
  commit and amend; stash, or snapshot the changes and keep them in place;
  compare the working tree, the index and `HEAD` as a whole; resolve conflicts. Changed files as folder
  trees, the staged apart from the unstaged; ignore, stop tracking, rename, trash or restore a file from
  its menu; commit templates and recent messages; diff options for context
  lines and whitespace.
- **Branching:** merge, rebase, cherry-pick, revert and reset, onto any
  revision picked by name or typed; create, rename and delete branches and
  tags; a branch from a stash.
- **Submodules:** initialize, update (recursively), fetch, synchronize, add,
  move, change URL and remove; check out a revision inside one; open one as a
  repository; a submodule's change in a diff lists the commits it brings.
- **Worktrees:** add one for a branch, a new branch or a commit; lock, move,
  remove and prune; open one as a repository.
- **Remotes:** fetch, pull (merge, rebase or fast-forward only, stashing
  local changes around it) and push with progress, sync, push to any remote
  and name, push any commit to any remote branch, prune a remote without
  fetching, publish and delete tags and remote branches, open remotes,
  branches and commits on their website and start pull requests there;
  access tokens kept in the Keychain.
- **SSH:** `ssh://` and `user@host:path` remotes, logging in with Ed25519,
  ECDSA or RSA keys created in Wye or imported from an OpenSSH key file, kept
  in the Keychain; unknown or changed host keys are shown before connecting.
  The key exchange is a post-quantum hybrid (ML-KEM-768 with X25519) with
  servers that have it.
- **Every repository at once:** the list of repositories says, on each
  one's row, what is not committed or pushed there, what there is to pull,
  on the checked-out branch or another, whether the checks of an active
  branch failed, and which pull requests wait for your review, and folds
  the files, commits and pull requests away beneath it; ⇧⌘R goes back to
  it. Pull All (⌥⇧⌘P) brings every repository up to date and reports what
  could not be pulled.
- **Drag and drop:** a commit onto a branch to cherry-pick, onto the
  Branches or Tags heading to name it, or out of the window as a patch
  file; files out of the working copy or a commit; a patch file or other
  files onto the working copy; a repository's address onto the list to
  clone it.
- **On the system:** Shortcuts and Siri actions (pull, push, fetch, commit,
  check out, stash, pull all), widgets with Fetch and Pull buttons and for
  the Lock Screen, a Fetch All control, notifications that can pull,
  transfers that carry on in the background on iOS with their progress on
  the Lock Screen; on the Mac a menu bar item and Finder badges, both
  turned on in Settings.
- **App:** notices changes other tools make and refreshes; a full menu bar
  and keyboard shortcuts, also on iPad; window tabs on macOS (⌘T); quick open (⇧⌘O) for branches, tags
  and repositories; repository groups, search and sorting.

See [roadmap.md](roadmap.md) for what comes next,
[missing-features.md](missing-features.md) for everything not built
yet, and [app-store.md](app-store.md) for how releases are made.

## Building

Requires Xcode 27 or later; the app runs on macOS 27 and iOS 27 or later.
The first build fetches the Swift packages SSH is built on, at the versions
pinned in `Package.resolved`.

```bash
git clone --recurse-submodules <this repository>
```

```bash
make run
```

Or open `Wye.xcodeproj` and run the Wye scheme on a Mac, iPhone or iPad.
`make test` runs the tests, `make ios` builds for the simulator and
`make strings` brings the string catalogs up to date with the sources.

## Screenshots

`scripts/screenshots.sh` remakes every screenshot in README.md, light and
dark, on the Mac, iPhone and iPad, from a demo repository it makes afresh
each time. `scripts/screenshots.sh --install` puts them in
`docs/screenshots/` as AVIF, changing only the ones whose picture changed.
`make screenshots` does the same. The Mac shots need Screen Recording
permission for the terminal that runs it, and the Mac to themselves for a
minute.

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

Platform differences are kept to one file,
`Sources/WyeUI/Support/Platform.swift`.

## Licenses

Wye is licensed under the Apache License 2.0; see [LICENSE](../LICENSE).

libgit2 is licensed under the GNU GPL version 2 with a linking exception that
permits linking it into programs under other licenses. It is included as a
submodule, not copied into this repository, and is used unmodified. See
`Vendor/libgit2/COPYING`.

SwiftNIO, SwiftNIO SSH, SwiftNIO Transport Services, Swift Crypto, Swift
Atomics and Swift Collections are Swift packages under the Apache License
2.0, fetched by Swift Package Manager; their licences are in
`Vendor/ThirdPartyLicenses/`.
