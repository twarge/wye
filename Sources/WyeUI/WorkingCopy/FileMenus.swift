import GitKit
import QuickLook
import SwiftUI

/// The actions on a changed file beyond staging and discarding: open it,
/// copy its path, rename it, ignore it, stop tracking it.
///
/// Opening, renaming and ignoring are the one file's. The rest take the
/// files selected with it, where they apply, and say how many.
struct WorkingCopyFileMenu: View {
    var model: RepositoryModel
    var entry: StatusEntry
    /// The files selected with this one, itself among them, when its row is
    /// one of several selected.
    var selected: [StatusEntry] = []

    var body: some View {
        let path = entry.path
        let isOnDisk = entry.unstaged != .deleted
        let targets = FileMenuTargets(entry: entry, selected: selected)
        if isOnDisk {
            OpenFileButtons(model: model, path: path)
        }
        CopyPathMenu(model: model, paths: targets.all)
        Section {
            if isOnDisk, !entry.isConflicted, targets.all.count == 1 {
                Button("Rename or Move…", systemImage: "pencil") {
                    model.fileRequests.pending = .rename(path: path)
                }
            }
            if !targets.untracked.isEmpty {
                let count = targets.untracked.count
                Button(count == 1 ? "\(Platform.trashTitle)…" : "\(Platform.trashTitle) (\(count.formatted()) Files)…",
                       systemImage: "trash", role: .destructive) {
                    model.fileRequests.pending = .trash(paths: targets.untracked)
                }
            }
        }
        Section {
            IgnoreMenu(model: model, path: path, isFolder: false)
            if !targets.tracked.isEmpty {
                let count = targets.tracked.count
                Button(count == 1 ? "Stop Tracking…" : "Stop Tracking \(count.formatted()) Files…", systemImage: "eye.slash") {
                    model.fileRequests.pending = .stopTracking(paths: targets.tracked, afterIgnoring: false)
                }
                Button(count == 1 ? "Assume Unchanged" : "Assume \(count.formatted()) Files Unchanged", systemImage: "lock") {
                    Task { await model.setAssumeUnchanged(true, for: targets.tracked) }
                }
                .help(count == 1 ? "Stop looking for changes to this file until this is undone"
                      : "Stop looking for changes to these files until this is undone")
            }
        }
    }
}

/// What a changed file's menu acts on: the file, or the files selected
/// with it, narrowed to those each action applies to. An action that does
/// not apply to the file itself is not offered for the others either.
struct FileMenuTargets: Hashable {
    /// Every file, for copying paths.
    var all: [String]
    /// The untracked ones, which can be moved to the Trash.
    var untracked: [String]
    /// The ones in the index and not in conflict, which can leave it or
    /// be assumed unchanged.
    var tracked: [String]

    init(entry: StatusEntry, selected: [StatusEntry]) {
        let entries = selected.count > 1 && selected.contains { $0.path == entry.path } ? selected : [entry]
        all = entries.map(\.path)
        untracked = Self.isUntracked(entry) ? entries.filter(Self.isUntracked).map(\.path) : []
        tracked = Self.isTracked(entry) ? entries.filter(Self.isTracked).map(\.path) : []
    }

    private static func isUntracked(_ entry: StatusEntry) -> Bool {
        entry.unstaged == .untracked
    }

    /// In the index: neither untracked nor staged for deletion.
    private static func isTracked(_ entry: StatusEntry) -> Bool {
        entry.unstaged != .untracked && entry.staged != .deleted && !entry.isConflicted
    }
}

/// The actions on a folder of the tree of changed files.
struct WorkingCopyFolderMenu: View {
    var model: RepositoryModel
    var node: FileTreeNode

    var body: some View {
        let path = node.path
        if model.fileExists(path), DocumentPackages.isPackage(path: path) {
            // A document package opens as the one file it is.
            OpenFileButtons(model: model, path: path)
        } else if Platform.canRevealFiles, model.fileExists(path) {
            Button(Platform.revealInFileBrowserTitle, systemImage: "folder") {
                Platform.revealInFileBrowser(model.fileURL(for: path))
            }
        }
        CopyPathMenu(model: model, paths: [path])
        Section {
            IgnoreMenu(model: model, path: path, isFolder: true)
            let tracked = node.entries.filter { $0.unstaged != .untracked && $0.staged != .deleted && !$0.isConflicted }
            if !tracked.isEmpty {
                Button("Stop Tracking Folder…", systemImage: "eye.slash") {
                    model.fileRequests.pending = .stopTracking(paths: [path + "/"], afterIgnoring: false)
                }
            }
        }
    }
}

/// The actions on an ignored or assumed-unchanged file, which git does not
/// list as changed.
struct WorkingCopyHiddenFileMenu: View {
    var model: RepositoryModel
    /// A folder's ends in `/`.
    var path: String

    var body: some View {
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        if model.fileExists(trimmed) {
            if path.hasSuffix("/"), !DocumentPackages.isPackage(path: trimmed) {
                if Platform.canRevealFiles {
                    Button(Platform.revealInFileBrowserTitle, systemImage: "folder") {
                        Platform.revealInFileBrowser(model.fileURL(for: trimmed))
                    }
                }
            } else {
                OpenFileButtons(model: model, path: trimmed)
            }
        }
        CopyPathMenu(model: model, paths: [trimmed])
    }
}

/// Open, Quick Look and Reveal for a file that is on disk.
private struct OpenFileButtons: View {
    var model: RepositoryModel
    var path: String

    var body: some View {
        let url = model.fileURL(for: path)
        Section {
            if Platform.canOpenFilesInOtherApps {
                Button("Open", systemImage: "arrow.up.forward.app") {
                    Platform.openWithDefaultApp(url)
                }
                .help("Open the file in the app the system uses for it")
                OpenWithMenu(url: url)
            }
            Button("Quick Look", systemImage: "eye") {
                model.fileRequests.quickLook = url
            }
            if Platform.sharesFilesToOpenThem {
                // The share sheet lists the apps that open the file.
                ShareLink("Share…", item: url)
            }
            if Platform.canRevealFiles {
                Button(Platform.revealInFileBrowserTitle, systemImage: "folder") {
                    Platform.revealInFileBrowser(url)
                }
            }
        }
    }
}

/// The apps that can open a file, the one the system uses for it first.
/// It asks for them only when the menu is built, not with the row.
struct OpenWithMenu: View {
    var url: URL

    var body: some View {
        Menu("Open With", systemImage: "arrow.up.forward.app") {
            let apps = Platform.appsToOpen(url)
            if let preferred = apps.preferred {
                button(preferred)
                if !apps.others.isEmpty {
                    Divider()
                }
            }
            ForEach(apps.others) { button($0) }
        }
    }

    private func button(_ app: Platform.OpeningApp) -> some View {
        Button {
            Platform.open(url, with: app.url)
        } label: {
            if let icon = app.icon {
                Label { Text(app.name) } icon: { icon }
            } else {
                Text(app.name)
            }
        }
    }
}

/// Copies paths as git names them, or as the file system does: a line each.
private struct CopyPathMenu: View {
    var model: RepositoryModel
    var paths: [String]

    var body: some View {
        Menu(paths.count == 1 ? "Copy Path" : "Copy \(paths.count.formatted()) Paths", systemImage: "doc.on.doc") {
            Button(paths.count == 1 ? "Relative Path" : "Relative Paths") {
                Platform.copyToClipboard(paths.joined(separator: "\n"))
            }
            Button(paths.count == 1 ? "Full Path" : "Full Paths") {
                Platform.copyToClipboard(paths.map { model.fileURL(for: $0).path }.joined(separator: "\n"))
            }
        }
    }
}

/// Ignore rules for a file or folder, in `.gitignore` or kept to this clone.
private struct IgnoreMenu: View {
    var model: RepositoryModel
    var path: String
    var isFolder: Bool

    @Environment(\.requestCustomIgnore) private var requestCustomIgnore

    var body: some View {
        Menu("Add to .gitignore", systemImage: "eye.slash.circle") {
            choices(in: .shared)
            customPattern(in: .shared)
            Divider()
            Menu("Ignore Privately") {
                choices(in: .local)
                customPattern(in: .local)
            }
            .help("Rules kept in .git/info/exclude, which is never committed")
        }
    }

    /// A rule of one's own, starting from this file's or folder's.
    private func customPattern(in file: IgnoreFile) -> some View {
        Button("Custom Pattern…") {
            requestCustomIgnore(CustomIgnoreRequest(
                pattern: isFolder ? IgnorePattern.folder(path) : IgnorePattern.file(path), file: file
            ))
        }
    }

    @ViewBuilder
    private func choices(in file: IgnoreFile) -> some View {
        let parts = path.splitPath
        if isFolder {
            button("Folder “\(parts.name)”", IgnorePattern.folder(path), file)
        } else {
            button("“\(parts.name)”", IgnorePattern.file(path), file)
            if !parts.folder.isEmpty {
                button("Folder “\(parts.folder.splitPath.name)”", IgnorePattern.folder(parts.folder), file)
            }
            if let pattern = IgnorePattern.fileExtension(of: path), let name = IgnorePattern.extensionName(of: path) {
                button("All “\(name)” Files", pattern, file)
            }
        }
    }

    private func button(_ title: String, _ pattern: String, _ file: IgnoreFile) -> some View {
        Button(title) {
            Task { await model.ignore(pattern, in: file) }
        }
        .help("Adds “\(pattern)” to \(file == .shared ? ".gitignore" : ".git/info/exclude")")
    }
}

extension FileActions {
    /// An action on a commit's file that runs at once.
    struct Command: Identifiable {
        var title: String
        var systemImage: String
        var action: @MainActor () -> Void

        var id: String { title }
    }

    /// These actions with the working copy's on top: opening the file and
    /// finding it on disk, restoring it, copying its path.
    @MainActor func adding(workingCopyCommandsFor file: FileDiff, in commitID: OID, model: RepositoryModel) -> FileActions {
        var actions = self
        guard !model.repository.isBare else { return actions }
        let path = file.path
        actions.workingCopyFile = model.fileURL(for: path)
        if file.change != .deleted {
            actions.commands.append(Command(title: "Restore This Version to Working Copy", systemImage: "arrow.uturn.backward") {
                Task { await model.requestRestore(path, from: commitID) }
            })
        }
        actions.commands.append(Command(title: "Copy Path", systemImage: "doc.on.doc") {
            Platform.copyToClipboard(path)
        })
        actions.commands.append(Command(title: "Copy Full Path", systemImage: "doc.on.doc") {
            Platform.copyToClipboard(model.fileURL(for: path).path)
        })
        return actions
    }
}

/// Open, Open With and Reveal for a commit's file as the working copy has
/// it, offered only while it is on disk there.
struct WorkingCopyFileButtons: View {
    var url: URL

    var body: some View {
        if FileManager.default.fileExists(atPath: url.path) {
            Section {
                if Platform.canOpenFilesInOtherApps {
                    Button("Open", systemImage: "arrow.up.forward.app") {
                        Platform.openWithDefaultApp(url)
                    }
                    .help("Open the working copy’s file in the app the system uses for it")
                    OpenWithMenu(url: url)
                }
                if Platform.sharesFilesToOpenThem {
                    ShareLink("Share…", item: url)
                }
                if Platform.canRevealFiles {
                    Button(Platform.revealInFileBrowserTitle, systemImage: "folder") {
                        Platform.revealInFileBrowser(url)
                    }
                }
            }
        }
    }
}

/// The commands of a file's actions, after a divider, for its context menu.
struct FileCommandButtons: View {
    var commands: [FileActions.Command]

    var body: some View {
        if !commands.isEmpty {
            Divider()
            ForEach(commands) { command in
                Button(command.title, systemImage: command.systemImage) { command.action() }
            }
        }
    }
}

extension View {
    /// The confirmations, the rename prompt and Quick Look for file actions
    /// asked for anywhere in a repository window.
    func fileRequestDialogs(_ model: RepositoryModel) -> some View {
        modifier(FileRequestDialogs(model: model, requests: model.fileRequests))
    }
}

private struct FileRequestDialogs: ViewModifier {
    var model: RepositoryModel
    @Bindable var requests: FileRequests

    @State private var newPath = ""

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                confirmationTitle,
                isPresented: binding(isShown: { $0.needsConfirmation }),
                titleVisibility: .visible,
                presenting: requests.pending
            ) { request in
                switch request {
                case .trash(let paths):
                    Button(Platform.trashTitle, role: .destructive) {
                        Task { await model.trashUntrackedFiles(paths) }
                    }
                case .stopTracking(let paths, _):
                    Button("Stop Tracking", role: .destructive) {
                        Task { await model.stopTracking(paths) }
                    }
                case .restore(let path, let commit):
                    Button("Restore", role: .destructive) {
                        Task { await model.restore(path, from: commit) }
                    }
                case .rename:
                    EmptyView()
                }
            } message: { request in
                Text(message(for: request))
            }
            .alert(
                "Rename or Move",
                isPresented: binding(isShown: { if case .rename = $0 { true } else { false } }),
                presenting: requests.pending
            ) { request in
                if case .rename(let path) = request {
                    TextField("New Path", text: $newPath)
                        .autocorrectionDisabled()
                        .noAutocapitalization()
                    Button("Cancel", role: .cancel) {}
                    Button("Move") {
                        let destination = newPath
                        Task { await model.moveFile(path, to: destination) }
                    }
                    .disabled(newPath.trimmingCharacters(in: .whitespaces).isEmpty || newPath == path)
                }
            } message: { request in
                if case .rename(let path) = request {
                    Text("A new path for “\(path)”, from the top of the repository. A tracked file’s move is staged, as git mv stages it.")
                }
            }
            .onChange(of: requests.pending) {
                if case .rename(let path) = requests.pending {
                    newPath = path
                }
            }
            .quickLookPreview($requests.quickLook)
    }

    private func binding(isShown: @escaping (FileRequest) -> Bool) -> Binding<Bool> {
        Binding {
            requests.pending.map(isShown) ?? false
        } set: { isPresented in
            if !isPresented, let pending = requests.pending, isShown(pending) {
                requests.pending = nil
            }
        }
    }

    private var confirmationTitle: String {
        switch requests.pending {
        case .trash(let paths):
            paths.count == 1
                ? "\(Platform.trashTitle) “\(paths[0].splitPath.name)”?"
                : "\(Platform.trashTitle) (\(paths.count.formatted()) Files)?"
        case .stopTracking(let paths, true):
            paths.count == 1
                ? "Stop Tracking “\(paths[0].splitPath.name)” Too?"
                : "Stop Tracking the \(paths.count.formatted()) Tracked Files the Rule Matches?"
        case .stopTracking(let paths, false):
            paths.count == 1 ? "Stop Tracking “\(paths[0].splitPath.name)”?" : "Stop Tracking \(paths.count.formatted()) Files?"
        case .restore(let path, _): "Replace the Working Copy’s “\(path.splitPath.name)”?"
        case .rename, nil: ""
        }
    }

    private func message(for request: FileRequest) -> String {
        switch request {
        case .trash(let paths) where paths.count == 1:
            return "“\(paths[0])” is not tracked, so git has no copy of it. \(Platform.trashNote)"
        case .trash(let paths):
            return "\(DiscardRequest.list(paths)) are not tracked, so git has no copy of them. \(Platform.trashNotes)"
        case .stopTracking(let paths, let afterIgnoring):
            let subject = paths.count == 1 ? "“\(paths[0])”" : paths.prefix(5).map { "“\($0)”" }.joined(separator: ", ")
                + (paths.count > 5 ? " and \((paths.count - 5).formatted()) more" : "")
            let why = afterIgnoring ? "git keeps showing changes to tracked files, even ignored ones. " : ""
            return "\(why)\(subject) stays on disk as it is, but leaves the index: the next commit removes it from the repository, and from other working copies when they pull it. Changes staged for it are unstaged."
        case .restore(let path, let commit):
            return "“\(path)” in the working tree becomes its version at \(commit.abbreviated()). Its changes that are not staged are lost and cannot be recovered; staged changes stay in the index."
        case .rename:
            return ""
        }
    }
}

private extension FileRequest {
    var needsConfirmation: Bool {
        if case .rename = self { false } else { true }
    }
}
