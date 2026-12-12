import GitKit
import SwiftUI

extension View {
    /// Shows the remote sheets that menus ask for.
    func remoteSheets(_ model: RepositoryModel) -> some View {
        modifier(RemoteSheets(model: model))
    }
}

private struct RemoteSheets: ViewModifier {
    @Bindable var model: RepositoryModel

    func body(content: Content) -> some View {
        @Bindable var remotes = model.remotes
        content.sheet(item: $remotes.sheet) { sheet in
            switch sheet {
            case .pull(let remoteBranch):
                PullSheet(model: model, from: remoteBranch)
            case .fetchOptions:
                FetchOptionsSheet(model: model)
            case .pushTo(let branch):
                PushSheet(model: model, branch: branch)
            case .editRemote(let remote):
                RemoteEditor(model: model, subject: .existing(remote))
            case .renameRemote(let remote):
                RenameRemoteSheet(model: model, remote: remote)
            case .removeRemote(let remote):
                RemoveRemoteSheet(model: model, remote: remote)
            case .deleteRemoteBranch(let branch):
                DeleteRemoteBranchSheet(model: model, branch: branch)
            case .renameRemoteBranch(let branch):
                RenameRemoteBranchSheet(model: model, branch: branch)
            case .deleteRemoteTag(let tag):
                DeleteRemoteTagSheet(model: model, tag: tag)
            }
        }
    }
}

// MARK: Pull and fetch

/// What a pull is about to do, to look over and change before it happens:
/// which branch of which remote comes into the current branch, by merging
/// or by rebasing, and whether local changes are set aside around it.
struct PullSheet: View {
    var model: RepositoryModel
    /// Runs the pull settled on: the repository's window runs it on its
    /// model when this is `nil`; the list of repositories, which opened the
    /// repository for it, runs it and says how it went.
    var run: ((PullChoice) -> Void)?

    @State private var remote: String
    /// A remote branch by full name; empty when the remote has none here.
    @State private var source: String
    /// How a pull goes here when nothing is chosen. Fast-forward only
    /// stands when the pull does not rebase, as `pull.ff = only` does.
    @State private var defaultMode = RemotePreferences.pullMode
    @State private var rebases = RemotePreferences.pullMode == .rebase
    @State private var autostash: Bool

    init(model: RepositoryModel, from remoteBranch: String? = nil, run: ((PullChoice) -> Void)? = nil) {
        self.model = model
        self.run = run
        let remote = remoteBranch.map { model.remoteParts(of: $0).remote }
            ?? model.defaultRemoteName ?? model.remoteNames.first ?? ""
        _remote = State(initialValue: remote)
        _source = State(initialValue: remoteBranch ?? model.pullSource(on: remote) ?? "")
        _autostash = State(initialValue: model.autostashPolicy == .always)
    }

    var body: some View {
        BranchingSheetForm(title: "Pull", confirmTitle: "Pull", canConfirm: canPull, confirm: pull) {
            SheetSection {
                Picker("Remote", selection: $remote) {
                    ForEach(model.remoteNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .onChange(of: remote) { _, remote in
                    source = model.pullSource(on: remote) ?? ""
                }
                Picker("Branch", selection: $source) {
                    if branches.isEmpty {
                        Text("None").tag("")
                    }
                    ForEach(branches) { branch in
                        Text(name(of: branch)).tag(branch.id)
                    }
                }
                .disabled(branches.isEmpty)
                LabeledContent("Into", value: model.headBranchName ?? "Detached HEAD")
            } note: {
                Text(summary)
            }
            Section {
                Toggle("Rebase Instead of Merge", isOn: $rebases)
                Toggle("Stash and Reapply Local Changes", isOn: $autostash)
            }
            if canPull {
                MergePreviewSection(model: model, operation: mode.previewOperation(of: source), note: MergePreviewText.pullNote)
            }
        }
        .task {
            defaultMode = await model.defaultPullMode()
            rebases = defaultMode == .rebase
        }
    }

    private var branches: [Branch] { model.branches(onRemote: remote) }

    /// A branch as its remote names it: `main` for `origin/main`.
    private func name(of branch: Branch) -> String {
        String(branch.name.dropFirst(remote.count + 1))
    }

    private var mode: PullMode {
        PullSheetText.mode(rebases: rebases, default: defaultMode)
    }

    private var summary: String {
        PullSheetText.summary(
            remote: remote, source: source.isEmpty ? nil : RepositoryModel.displayName(ofReference: source),
            into: model.headBranchName, mode: mode
        )
    }

    private var canPull: Bool {
        model.headBranchName != nil && !source.isEmpty
    }

    private func pull() {
        // Switched on, local changes are stashed. Left off, the setting
        // stands: it may still ask once they turn out to be in the way.
        // Switched off where the setting is to stash always, they are not.
        let autostash: Bool? = autostash ? true : model.autostashPolicy == .always ? false : nil
        let isUpstream = model.currentBranch?.upstream.map { "refs/remotes/\($0.name)" } == source
        let choice = PullChoice(source: isUpstream ? nil : source, mode: mode, autostash: autostash)
        if let run {
            run(choice)
        } else {
            Task { [model] in await model.pull(choice) }
        }
    }
}

/// A pull as the Pull sheet settles on it: which remote branch comes into
/// the current one, and how.
struct PullChoice: Hashable, Sendable {
    /// The remote branch, by full name; `nil` is the current branch's
    /// upstream.
    var source: String?
    /// `nil` is how a pull goes here when nothing is chosen.
    var mode: PullMode?
    /// Whether local changes are stashed first; `nil` leaves it to the
    /// setting, which may ask once they turn out to be in the way.
    var autostash: Bool?
}

/// The Pull sheet's starting choice and its account of what will happen:
/// pure, so they can be tested.
enum PullSheetText {
    /// How the pull goes: by rebasing when that is chosen, otherwise by
    /// merging, or only fast-forwarding where that is the setting.
    static func mode(rebases: Bool, default mode: PullMode) -> PullMode {
        rebases ? .rebase : mode == .fastForwardOnly ? .fastForwardOnly : .merge
    }

    /// The branch of `remote`, by full name, that a pull starts on: the
    /// current branch's upstream when it is there, otherwise the branch of
    /// the current one's name, otherwise the one the remote has checked
    /// out, otherwise its first. `upstream` is as it is written
    /// (`origin/main`), `current` the checked-out branch's short name.
    static func source(on remote: Remote, upstream: String?, current: String?) -> String? {
        let head = "refs/remotes/\(remote.name)/HEAD"
        let branches = remote.branches.filter { $0.id != head }
        if let upstream, let tracked = branches.first(where: { $0.name == upstream }) {
            return tracked.id
        }
        if let current, let namesake = branches.first(where: { $0.name == "\(remote.name)/\(current)" }) {
            return namesake.id
        }
        if let checkedOut = remote.branches.first(where: { $0.id == head }),
           let main = branches.first(where: { $0.target == checkedOut.target }) {
            return main.id
        }
        return branches.first?.id
    }

    /// `source` is the remote branch as it is written (`origin/main`),
    /// `into` the checked-out branch; either is `nil` when there is none.
    static func summary(remote: String, source: String?, into: String?, mode: PullMode) -> String {
        guard let into else { return "HEAD is detached. Check out a branch to pull into it." }
        guard let source else {
            return remote.isEmpty
                ? "This repository has no remote to pull from."
                : "No branch of “\(remote)” is known here yet. Fetch it first."
        }
        let fetches = "Fetches “\(remote)”, then "
        switch mode {
        case .merge:
            return fetches + "merges “\(source)” into “\(into)”."
        case .rebase:
            return fetches + "rebases “\(into)” onto “\(source)”."
        case .fastForwardOnly:
            return fetches + "moves “\(into)” forward to “\(source)”. Pulls are set to fast-forward only, "
                + "so it is refused if “\(into)” has commits of its own."
        }
    }
}

/// Fetch one remote or all, choosing whether to prune and which tags come.
struct FetchOptionsSheet: View {
    var model: RepositoryModel

    /// A remote's name; empty for every remote.
    @State private var remote = ""
    @State private var prune = true
    @State private var tags = FetchTags.automatic

    var body: some View {
        BranchingSheetForm(title: "Fetch", confirmTitle: "Fetch", canConfirm: model.hasRemotes, confirm: fetch) {
            Section {
                Picker("From", selection: $remote) {
                    Text("All Remotes").tag("")
                    ForEach(model.remoteNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
            }
            SheetSection {
                Toggle("Remove Deleted Remote Branches", isOn: $prune)
                Picker("Tags", selection: $tags) {
                    ForEach(FetchTags.allCases, id: \.self) { tags in
                        Text(tags.title).tag(tags)
                    }
                }
            } note: {
                Text(tags.explanation)
            }
        }
    }

    private func fetch() {
        let (remote, prune, tags) = (remote, prune, tags)
        Task { await model.fetch(remote: remote.isEmpty ? nil : remote, prune: prune, tags: tags) }
    }
}

extension FetchTags {
    var title: String {
        switch self {
        case .automatic: "As Usual"
        case .all: "All Tags"
        case .none: "No Tags"
        }
    }

    var explanation: String {
        switch self {
        case .automatic: "Tags come as the remote’s configuration says: usually the remote’s tags."
        case .all: "Every tag on the remote comes, wherever it points."
        case .none: "No tags are fetched."
        }
    }
}

// MARK: Push

/// What a push is about to do, to look over and change before it happens:
/// which local branch goes to which remote and branch, whether the tags go
/// along, and whether the remote branch may be overwritten.
struct PushSheet: View {
    var model: RepositoryModel
    /// Runs the push settled on: the repository's window runs it on its
    /// model when this is `nil`; the list of repositories, which opened the
    /// repository for it, runs it and says how it went.
    var run: ((PushRequest) -> Void)?

    @State private var branch: String
    /// The remote and the branch on it that the push goes to.
    @State private var target: PushTarget
    @State private var pushesTags: Bool
    @State private var force = false

    init(model: RepositoryModel, branch: String?, run: ((PushRequest) -> Void)? = nil) {
        self.model = model
        self.run = run
        _pushesTags = State(initialValue: model.pushesAllTags)
        let branch = branch ?? model.snapshot?.head.branchName ?? model.snapshot?.branches.first?.id ?? ""
        _branch = State(initialValue: branch)
        _target = State(initialValue: model.defaultPushTarget(for: branch))
    }

    var body: some View {
        BranchingSheetForm(
            title: "Push", confirmTitle: force ? "Force Push" : "Push", isDestructive: force, canConfirm: canPush,
            confirm: push
        ) {
            SheetSection {
                Picker("Branch", selection: $branch) {
                    ForEach(model.snapshot?.branches ?? []) { branch in
                        Text(branch.name).tag(branch.id)
                    }
                }
                .onChange(of: branch) { _, branch in
                    target = model.defaultPushTarget(for: branch)
                }
                let choices = PushTarget.choices(
                    default: model.defaultPushTarget(for: branch),
                    branch: RepositoryModel.displayName(ofReference: branch), remotes: model.snapshot?.remotes ?? []
                )
                if choices.isEmpty {
                    LabeledContent("To", value: "No Remotes")
                } else {
                    Picker("To", selection: $target) {
                        ForEach(choices) { choice in
                            Label(choice.title, systemImage: "arrow.triangle.branch").tag(choice.target)
                            if choice.isDefault, choices.count > 1 { Divider() }
                        }
                    }
                }
            } note: {
                Text(summary)
            }
            SheetSection {
                Toggle("Push All Tags", isOn: $pushesTags)
                Toggle("Force Push", isOn: $force)
            } note: {
                if force {
                    Text("Commits on \(destination) that are not on this branch will be lost. "
                         + "Wye refuses if the remote branch changed since the last fetch. Tags are never forced.")
                }
            }
        }
    }

    private var remote: String { target.remote }

    private var trimmedName: String { target.branch }

    private var destination: String {
        remote.isEmpty || trimmedName.isEmpty ? "the remote" : "“\(remote)/\(trimmedName)”"
    }

    private var summary: String {
        PushSheetText.summary(
            branch: RepositoryModel.displayName(ofReference: branch), destination: destination,
            ahead: aheadOfDestination, isNew: isNewOnRemote, pushesTags: pushesTags, force: force
        )
    }

    /// The remote branch as the last fetch left it, if there is one.
    private var tracked: Branch? {
        let id = "refs/remotes/\(remote)/\(trimmedName)"
        return model.snapshot?.remotes.flatMap(\.branches).first { $0.id == id }
    }

    private var isNewOnRemote: Bool { tracked == nil }

    /// The branch's upstream, when that is where it is being pushed.
    private var upstreamAtDestination: Branch.Upstream? {
        guard let upstream = model.snapshot?.branches.first(where: { $0.id == branch })?.upstream,
              upstream.name == "\(remote)/\(trimmedName)" else { return nil }
        return upstream
    }

    /// How many commits the push sends, when the destination is the
    /// branch's own upstream, which is what the count is kept for.
    private var aheadOfDestination: Int? { upstreamAtDestination?.ahead }

    private var canPush: Bool {
        !branch.isEmpty && !remote.isEmpty && !trimmedName.isEmpty
    }

    private func push() {
        let request = PushRequest(
            branch: branch, target: target, setsUpstream: model.tracksNothing(branch), includingTags: pushesTags, force: force
        )
        if let run {
            run(request)
        } else {
            Task { [model] in await model.push(request) }
        }
    }
}

/// A push as the Push sheet settles on it: which local branch goes to
/// which remote and branch, and how.
struct PushRequest: Hashable, Sendable {
    /// The local branch, by full reference name.
    var branch: String
    var target: PushTarget
    /// Whether the branch is to track where it goes: one that tracks
    /// nothing yet does.
    var setsUpstream: Bool
    var includingTags: Bool
    var force: Bool
}

extension RepositoryModel {
    /// Whether a local branch, by full reference name, tracks no upstream.
    func tracksNothing(_ branch: String) -> Bool {
        snapshot?.branches.first { $0.id == branch }?.upstream == nil
    }

    /// What the Push sheet starts with for the checked-out branch, as a
    /// push of its own: where the branch goes unless another is picked.
    /// `nil` when `HEAD` is on no branch with commits.
    var defaultPushRequest: PushRequest? {
        guard let branch = currentBranch?.id else { return nil }
        let target = defaultPushTarget(for: branch)
        guard !target.remote.isEmpty else { return nil }
        return PushRequest(
            branch: branch, target: target, setsUpstream: tracksNothing(branch), includingTags: pushesAllTags, force: false
        )
    }

    /// Pushes as the Push sheet settled. Returns why it failed, `nil` when
    /// it went; a failure is said in the window's notices already.
    @discardableResult
    func push(_ request: PushRequest) async -> (any Error)? {
        await push(
            branch: request.branch, to: request.target.remote, as: request.target.branch,
            setUpstream: request.setsUpstream, includingTags: request.includingTags, force: request.force
        )
    }
}

/// Where a push goes: a remote and a branch on it.
struct PushTarget: Hashable {
    var remote: String
    var branch: String

    /// One line of the Push sheet's To menu.
    struct Choice: Identifiable, Hashable {
        var target: PushTarget
        var title: String
        /// Where the branch goes unless another is picked: the first line.
        var isDefault = false

        var id: PushTarget { target }
    }

    /// What the To menu offers: the default first, then for each remote a
    /// new branch of the local one's name where it has none, and the
    /// branches it has. Nothing without a remote.
    ///
    /// - Parameter branch: The local branch's name, as shown.
    static func choices(default standard: PushTarget, branch: String, remotes: [Remote]) -> [Choice] {
        guard !standard.remote.isEmpty else { return [] }
        var choices = [Choice(target: standard, title: "default (\(standard.remote)/\(standard.branch))", isDefault: true)]
        for remote in remotes {
            let prefix = "refs/remotes/\(remote.name)/"
            let names = remote.branches.compactMap { $0.id.hasPrefix(prefix) ? String($0.id.dropFirst(prefix.count)) : nil }
                .filter { $0 != "HEAD" }
            var targets = names.map { Choice(target: PushTarget(remote: remote.name, branch: $0), title: "\(remote.name)/\($0)") }
            if !branch.isEmpty, !names.contains(branch) {
                targets.insert(Choice(
                    target: PushTarget(remote: remote.name, branch: branch), title: "\(remote.name)/\(branch) (new branch)"
                ), at: 0)
            }
            choices += targets.filter { $0.target != standard }
        }
        return choices
    }
}

extension RepositoryModel {
    /// Where a local branch is pushed unless the user picks elsewhere: its
    /// upstream, otherwise a branch of its own name on the usual remote.
    /// The remote is empty when the repository has none.
    func defaultPushTarget(for branch: String) -> PushTarget {
        let remote = pushRemote(for: branch) ?? ""
        return PushTarget(remote: remote, branch: pushDestination(for: branch, on: remote))
    }
}

/// The Push sheet's account of what will happen: pure, so it can be tested.
enum PushSheetText {
    static func summary(
        branch: String, destination: String, ahead: Int?, isNew: Bool, pushesTags: Bool, force: Bool
    ) -> String {
        var text: String
        if isNew {
            text = "Creates \(destination) from “\(branch)”"
        } else if let ahead {
            text = ahead == 0
                ? "\(destination) already has every commit of “\(branch)”"
                : "Sends \(ahead) \(ahead == 1 ? "commit" : "commits") of “\(branch)” to \(destination)"
        } else {
            text = "Sends “\(branch)” to \(destination)"
        }
        if pushesTags {
            text += ", with every tag in the repository"
        }
        text += "."
        if !force, !isNew {
            text += " A push that would drop commits on the remote is refused."
        }
        return text
    }
}

// MARK: Remotes

struct RenameRemoteSheet: View {
    var model: RepositoryModel
    var remote: Remote

    @State private var name: String

    init(model: RepositoryModel, remote: Remote) {
        self.model = model
        self.remote = remote
        _name = State(initialValue: remote.name)
    }

    var body: some View {
        BranchingSheetForm(title: "Rename Remote", confirmTitle: "Rename", canConfirm: canRename, confirm: rename) {
            SheetSection {
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
                    .noAutocapitalization()
            } note: {
                Text("Its remote branches, and the local branches that follow them, move to the new name.")
            }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private var canRename: Bool { !trimmed.isEmpty && trimmed != remote.name }

    private func rename() {
        let (remote, name) = (remote, trimmed)
        Task { await model.editRemote(remote, name: name, url: remote.url ?? "") }
    }
}

struct RemoveRemoteSheet: View {
    var model: RepositoryModel
    var remote: Remote

    var body: some View {
        BranchingSheetForm(title: "Remove Remote", confirmTitle: "Remove", isDestructive: true, confirm: remove) {
            SheetSection {
                LabeledContent("Remote", value: remote.name)
                LabeledContent("URL", value: remote.url ?? "None")
            } note: {
                Text(Self.consequences(of: remote))
            }
        }
    }

    static func consequences(of remote: Remote) -> String {
        let count = remote.branches.count
        return "Its \(count) remote \(count == 1 ? "branch goes" : "branches go") too. "
            + "Nothing on the remote itself is changed, and local branches are kept."
    }

    private func remove() {
        let remote = remote
        Task { await model.removeRemote(remote) }
    }
}

// MARK: Branches and tags on a remote

/// Confirms deleting a branch on its remote, which affects everyone using it.
struct DeleteRemoteBranchSheet: View {
    var model: RepositoryModel
    /// The remote branch, by full name.
    var branch: String

    var body: some View {
        BranchingSheetForm(
            title: "Delete Remote Branch", confirmTitle: "Delete", isDestructive: true,
            canConfirm: !model.isTransferring, confirm: delete
        ) {
            SheetSection {
                LabeledContent("Branch", value: parts.branch)
                LabeledContent("On", value: parts.remote)
            } note: {
                Text("Deletes “\(parts.branch)” on “\(parts.remote)” for everyone who uses it. Commits that "
                     + "only it holds there are lost unless someone still has them. "
                     + "Local branches here are kept.")
            }
        }
    }

    private var parts: (remote: String, branch: String) { model.remoteParts(of: branch) }

    private func delete() {
        let branch = branch
        Task { await model.deleteRemoteBranch(branch) }
    }
}

/// Renames a branch on its remote: pushes the new name, deletes the old.
struct RenameRemoteBranchSheet: View {
    var model: RepositoryModel
    var branch: String

    @State private var name: String

    init(model: RepositoryModel, branch: String) {
        self.model = model
        self.branch = branch
        _name = State(initialValue: model.remoteParts(of: branch).branch)
    }

    var body: some View {
        BranchingSheetForm(
            title: "Rename Remote Branch", confirmTitle: "Rename", isDestructive: true,
            canConfirm: canRename, confirm: rename
        ) {
            SheetSection {
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
                    .noAutocapitalization()
            } note: {
                Text("Pushes the branch to “\(parts.remote)” under the new name, then deletes "
                     + "“\(parts.branch)” there. Anyone else using the old name has to switch to the new one. "
                     + "Local branches that follow it here are switched for you.")
            }
        }
    }

    private var parts: (remote: String, branch: String) { model.remoteParts(of: branch) }
    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private var canRename: Bool {
        !trimmed.isEmpty && trimmed != parts.branch && !model.isTransferring
    }

    private func rename() {
        let (branch, name) = (branch, trimmed)
        Task { await model.renameRemoteBranch(branch, to: name) }
    }
}

/// Confirms deleting a tag on a chosen remote.
struct DeleteRemoteTagSheet: View {
    var model: RepositoryModel
    var tag: String

    @State private var remote: String

    init(model: RepositoryModel, tag: String) {
        self.model = model
        self.tag = tag
        _remote = State(initialValue: model.defaultRemoteName ?? model.remoteNames.first ?? "")
    }

    var body: some View {
        BranchingSheetForm(
            title: "Delete Tag on Remote", confirmTitle: "Delete", isDestructive: true,
            canConfirm: !remote.isEmpty && !model.isTransferring, confirm: delete
        ) {
            SheetSection {
                LabeledContent("Tag", value: RepositoryModel.displayName(ofReference: tag))
                Picker("Remote", selection: $remote) {
                    ForEach(model.remoteNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
            } note: {
                Text("Deletes the tag on “\(remote)” for everyone who uses it. The tag here is kept, "
                     + "and so are its commits.")
            }
        }
    }

    private func delete() {
        let (tag, remote) = (tag, remote)
        Task { await model.deleteRemoteTag(tag, on: remote) }
    }
}

extension RepositoryModel {
    /// A remote branch's remote and its name there: `origin` and `topic`
    /// for `refs/remotes/origin/topic`. The longest remote name that fits
    /// wins, since remote names can hold slashes.
    func remoteParts(of remoteBranch: String) -> (remote: String, branch: String) {
        let name = Self.displayName(ofReference: remoteBranch)
        let remote = remoteNames.filter { name.hasPrefix($0 + "/") }.max { $0.count < $1.count }
            ?? name.split(separator: "/").first.map(String.init) ?? name
        return (remote, String(name.dropFirst(min(name.count, remote.count + 1))))
    }
}
