import GitKit
import SwiftUI

/// A commit's details and the files it changed, what it changed, or the
/// files it holds, chosen above them. On macOS
/// a file, its history and its blame show beside the list of files, so
/// nothing opens on top and there is no Back; on iOS they open on top.
struct CommitDetailView: View {
    var model: RepositoryModel
    var commitID: OID?
    var emptyTitle: LocalizedStringKey = "No Commit Selected"
    /// Names the window after the commit, in a window of its own.
    var titlesWindow = false
    /// Where a parent's hash in the header goes: by default, to that commit
    /// in the history.
    var selectCommit: ((OID) -> Void)?

    @State private var mode = CommitDetailMode.commit
    /// What shows beside the list of files, on macOS.
    @State private var file: FileFocus?
    @State private var aspect = FileAspect.contents
    #if !os(macOS)
    @State private var path: [CommitRoute] = []
    #endif

    var body: some View {
        #if os(macOS)
        content
            .environment(\.openCommitRoute, OpenCommitRouteAction { show($0) })
        #else
        NavigationStack(path: $path) {
            content
                .navigationDestination(for: CommitRoute.self) { $0.destination(model) }
        }
        .environment(\.openCommitRoute, OpenCommitRouteAction { path.append($0) })
        // What was opened for one commit does not stay over the next.
        .onChange(of: commitID) {
            path = []
        }
        #endif
    }

    private var content: some View {
        CommitDetailContent(
            model: model, commitID: commitID, emptyTitle: emptyTitle, titlesWindow: titlesWindow,
            selectCommit: selectCommit ?? { model.history.selection = $0 },
            mode: $mode, file: $file, aspect: $aspect
        )
    }

    /// Shows a file, its history or its blame beside the list of files.
    private func show(_ route: CommitRoute) {
        let (path, commit, aspect): (String, OID, FileAspect) = switch route {
        case .file(let path, let commit): (path, commit, .contents)
        case .fileHistory(let path, let commit): (path, commit, .history)
        case .blame(let path, let commit): (path, commit, .blame)
        }
        if commit != commitID {
            (selectCommit ?? { model.history.selection = $0 })(commit)
        }
        // A folder's history keeps the folder chosen.
        if file?.path != path || aspect != .history {
            file = FileFocus(path: path)
        }
        self.aspect = aspect
        mode = .files
    }
}

/// What the commit detail shows: the commit, what it changed, or the files
/// it holds.
enum CommitDetailMode: Hashable {
    case commit
    case changes
    case files
}

private struct CommitDetailContent: View {
    var model: RepositoryModel
    var commitID: OID?
    var emptyTitle: LocalizedStringKey
    var titlesWindow: Bool
    var selectCommit: (OID) -> Void
    @Binding var mode: CommitDetailMode
    @Binding var file: FileFocus?
    @Binding var aspect: FileAspect

    @Environment(\.openCommitRoute) private var open
    @State private var loaded: Loaded?
    @State private var collapsed: Set<String> = []
    /// The parent a merge is compared with, remembered for that merge only.
    @State private var parentChoice: (commit: OID, index: Int)?
    /// The file chosen in the commit's list of files, for its changes to
    /// scroll to.
    @State private var scrollTarget: String?

    private struct Loaded {
        var commit: Commit
        var parentIndex: Int
        var files: [FileDiff]
    }

    private struct LoadKey: Hashable {
        var commitID: OID?
        var parentIndex: Int
        var diffOptions: DiffOptions
    }

    private var parentIndex: Int {
        guard let parentChoice, parentChoice.commit == commitID else { return 0 }
        return parentChoice.index
    }

    var body: some View {
        Group {
            if let loaded, loaded.commit.id == commitID {
                VStack(spacing: 0) {
                    modePicker
                    Divider()
                    switch mode {
                    case .commit:
                        overview(loaded)
                    case .changes:
                        changes(loaded)
                    case .files:
                        files(loaded)
                    }
                }
                .modifier(WindowTitle(isOn: titlesWindow, commit: loaded.commit, repository: model.name))
            } else if commitID == nil {
                ContentUnavailableView(emptyTitle, systemImage: "smallcircle.filled.circle")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: LoadKey(commitID: commitID, parentIndex: parentIndex, diffOptions: DiffPreferences.shared.options)) {
            await load()
        }
    }

    /// The commit's description, then the files it changed: choosing one
    /// shows its changes.
    private func overview(_ loaded: Loaded) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                description(of: loaded.commit)
                Divider()
                if loaded.commit.isMerge {
                    parentPicker(loaded.commit)
                        .padding(.top, 8)
                }
                ChangedFileList(files: loaded.files) { file in
                    scrollTarget = file.id
                    collapsed.remove(file.id)
                    mode = .changes
                } actions: { file in
                    FileActions(for: file, in: loaded.commit.id, open: open)
                        .adding(workingCopyCommandsFor: file, in: loaded.commit.id, model: model)
                }
                .padding(.vertical, 8)
            }
        }
    }

    /// A line on who made the commit, when and what it says, then what it
    /// changed, scrolling together.
    private func changes(_ loaded: Loaded) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    CommitSummaryLine(commit: loaded.commit)
                    Divider()
                        .padding(.bottom, 8)
                    if loaded.commit.isMerge {
                        parentPicker(loaded.commit)
                    }
                    changesSummary(loaded.files)
                    ForEach(loaded.files) { file in
                        // What the list of files scrolls to: the diff is
                        // several views in a row, which an id would be put on
                        // each of.
                        Color.clear
                            .frame(height: 0)
                            .id(file.id)
                        FileDiffView(
                        file: file,
                        isCollapsed: isCollapsed(file.id),
                        fileActions: FileActions(for: file, in: loaded.commit.id, open: open)
                            .adding(workingCopyCommandsFor: file, in: loaded.commit.id, model: model)
                    )
                }
                .diffPackages(loaded.files)
                }
                .padding(.bottom, 20)
            }
            .task(id: scrollTarget) {
                guard let target = scrollTarget else { return }
                // After the stack has laid out the rows above it.
                await Task.yield()
                proxy.scrollTo(target, anchor: .top)
                scrollTarget = nil
            }
        }
        .findInDiffs(loaded.files.map { FindableDiff($0) })
    }

    /// A line on who made the commit, when and what it says, over the
    /// files it holds.
    private func files(_ loaded: Loaded) -> some View {
        VStack(spacing: 0) {
            CommitSummaryLine(commit: loaded.commit)
            Divider()
            CommitFilesView(model: model, commitID: loaded.commit.id, file: $file, aspect: $aspect)
        }
    }

    /// Who made the commit and when, its hashes, its message and its note.
    private func description(of commit: Commit) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CommitHeader(commit: commit, labels: model.refLabels[commit.id] ?? [], showCommit: selectCommit)
                .textSelection(.enabled)
                .overlay(alignment: .bottomTrailing) { CommitSignatureBadge(model: model, commitID: commit.id) }
            Divider()
            message(of: commit)
                .textSelection(.enabled)
            CommitNoteSection(model: model, commit: commit)
        }
    }

    /// The choice of the commit, its changes or its files, above whichever
    /// is chosen.
    private var modePicker: some View {
        Picker("Show", selection: $mode) {
            Text("Commit").tag(CommitDetailMode.commit)
            Text("Changes").tag(CommitDetailMode.changes)
            Text("File View").tag(CommitDetailMode.files)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }

    /// A merge has a diff against each parent; this chooses which one.
    private func parentPicker(_ commit: Commit) -> some View {
        Picker("Compared with", selection: Binding {
            parentIndex
        } set: { index in
            parentChoice = (commit.id, index)
        }) {
            ForEach(commit.parentIDs.indices, id: \.self) { index in
                Text("Parent \(index + 1) (\(commit.parentIDs[index].abbreviated()))")
                    .tag(index)
            }
        }
        .pickerStyle(.menu)
        .fixedSize()
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func load() async {
        guard let commitID else {
            loaded = nil
            return
        }
        let parentIndex = parentIndex
        do {
            let commit = try await model.repository.commit(commitID)
            let files = try await model.repository.changes(in: commitID, parent: parentIndex, options: DiffPreferences.shared.options)
            guard !Task.isCancelled else { return }
            if loaded?.commit.id != commitID {
                collapsed = DiffPreferences.shared.initiallyCollapsed(files)
            }
            loaded = Loaded(commit: commit, parentIndex: parentIndex, files: files)
        } catch {
            model.report(error)
        }
    }

    /// The message, with its addresses and issue references as links.
    private func message(of commit: Commit) -> some View {
        let linker = model.messageLinker
        return VStack(alignment: .leading, spacing: 8) {
            Text(linker.attributed(commit.summary))
                .font(.headline)
            if !commit.body.isEmpty {
                Text(linker.attributed(commit.body))
                    .font(.body)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func changesSummary(_ files: [FileDiff]) -> some View {
        let additions = files.reduce(0) { $0 + $1.additions }
        let deletions = files.reduce(0) { $0 + $1.deletions }
        return HStack {
            Button(collapsed.isEmpty ? "Collapse All" : "Expand All") {
                collapsed = collapsed.isEmpty ? Set(files.map(\.id)) : []
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            Spacer(minLength: 12)
            Text(
                "\(counted(files.count, "changed file")) with \(counted(additions, "addition")) and \(counted(deletions, "deletion"))"
            )
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func counted(_ count: Int, _ noun: String) -> String {
        "\(count.formatted()) \(noun)\(count == 1 ? "" : "s")"
    }

    private func isCollapsed(_ id: String) -> Binding<Bool> {
        Binding {
            collapsed.contains(id)
        } set: { isCollapsed in
            if isCollapsed {
                collapsed.insert(id)
            } else {
                collapsed.remove(id)
            }
        }
    }
}

/// The files a commit changed, each with how it changed; choosing one shows
/// its changes, and its menu has what the header of its diff has.
private struct ChangedFileList: View {
    var files: [FileDiff]
    var choose: (FileDiff) -> Void
    var actions: (FileDiff) -> FileActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(files) { file in
                Button {
                    choose(file)
                } label: {
                    HStack(spacing: 8) {
                        FileChangeBadge(change: file.change)
                        Text(file.change == .renamed ? "\(file.oldPath) → \(file.path)" : file.path)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Spacer(minLength: 8)
                        if file.additions > 0 {
                            Text("+\(file.additions)")
                                .foregroundStyle(.green)
                        }
                        if file.deletions > 0 {
                            Text("−\(file.deletions)")
                                .foregroundStyle(.red)
                        }
                    }
                    .font(.callout.monospacedDigit())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Show the changes to this file")
                .contextMenu {
                    FileActionsMenuItems(actions: actions(file))
                    if file.submodule == nil {
                        DiffQuickLookButtons(old: file.oldItem, new: file.newItem)
                    }
                }
            }
        }
    }
}

/// One line on a commit, above its changes or its files: who made it, its
/// hash, when, and its summary.
private struct CommitSummaryLine: View {
    var commit: Commit

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(commit.author.name)
            Text(commit.id.abbreviated())
                .font(.code)
                .foregroundStyle(.secondary)
            Text(commit.author.date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                .foregroundStyle(.secondary)
            Text(commit.summary)
                .fontWeight(.medium)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .lineLimit(1)
        .textSelection(.enabled)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(commit.summary)
    }
}

private struct CommitHeader: View {
    var commit: Commit
    var labels: [RefLabel]
    var showCommit: (OID) -> Void

    /// Whether the committer and the parent and tree hashes show: what is
    /// seldom looked at, behind the disclosure triangle.
    @AppStorage("commitDetail.showsMore") private var showsMore = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button {
                    withAnimation(Platform.reducesMotion ? nil : .snappy) { showsMore.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(showsMore ? .degrees(90) : .zero)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsMore ? "Show Less" : "Show More")
                .help(showsMore ? "Hide the committer and the parent and tree hashes"
                      : "Show the committer and the parent and tree hashes")
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 5) {
                    row("Author") { Text(commit.author.nameAndEmail) }
                    row("Author Date") { date(commit.author.date) }
                    if !labels.isEmpty {
                        row("Refs") {
                            HStack(spacing: 4) {
                                ForEach(labels) { RefBadge(label: $0) }
                            }
                        }
                    }
                    row("Commit Hash") { hash(commit.id) }
                    if showsMore {
                        row("Committer") { Text(commit.committer.nameAndEmail) }
                        row("Committer Date") { date(commit.committer.date) }
                        if !commit.parentIDs.isEmpty {
                            row(commit.parentIDs.count == 1 ? "Parent Hash" : "Parent Hashes") {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(commit.parentIDs, id: \.self) { parent in
                                        Button {
                                            showCommit(parent)
                                        } label: {
                                            hash(parent)
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(.tint)
                                        .help("Show this commit")
                                    }
                                }
                            }
                        }
                        row("Tree Hash") { hash(commit.treeID) }
                    }
                }
            }
            .font(.callout)
            Spacer(minLength: 0)
            Text(commit.author.initials)
                .font(.title2.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(.fill.secondary, in: .circle)
                .accessibilityHidden(true)
        }
        .padding(16)
    }

    private func row(_ title: LocalizedStringKey, @ViewBuilder value: () -> some View) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            value()
        }
    }

    private func date(_ date: Date) -> some View {
        Text(date, format: Date.FormatStyle(date: .long, time: .complete))
    }

    private func hash(_ id: OID) -> some View {
        Text(id.hex)
            .font(.code)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// A commit window's title: the commit's summary, over its hash and the
/// repository's name.
private struct WindowTitle: ViewModifier {
    var isOn: Bool
    var commit: Commit
    var repository: String

    func body(content: Content) -> some View {
        if isOn {
            content
                .navigationTitle(commit.summary)
                .navigationSubtitle("\(commit.id.abbreviated()) · \(repository)")
        } else {
            content
        }
    }
}
