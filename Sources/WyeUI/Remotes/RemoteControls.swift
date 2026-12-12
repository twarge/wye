import GitKit
import SwiftUI

extension View {
    /// Fetch, Pull and Push in the toolbar, with the running operation's
    /// progress.
    func remoteControls(for model: RepositoryModel) -> some View {
        modifier(RemoteControls(model: model))
    }

    /// The sheets, questions and notices of remote operations and of
    /// autostashing. On the whole window, so that they show whichever column
    /// asked for them, also when only the sidebar is on screen.
    func remoteDialogs(for model: RepositoryModel) -> some View {
        modifier(RemoteDialogs(model: model))
    }

    /// The question an ``AutostashBroker`` asks: whether to stash the local
    /// changes in an operation's way. `repository` names the repository
    /// where the window does not show which it is.
    func autostashQuestion(_ broker: AutostashBroker, in repository: String? = nil) -> some View {
        modifier(AutostashQuestion(broker: broker, repository: repository))
    }
}

private struct AutostashQuestion: ViewModifier {
    var broker: AutostashBroker
    var repository: String?

    func body(content: Content) -> some View {
        // Read here, so that the question shows as soon as it is asked.
        let action = broker.pendingAction
        content.confirmationDialog(
            title,
            isPresented: Binding { broker.pendingAction != nil } set: { if !$0 { broker.answer(false) } },
            titleVisibility: .visible
        ) {
            Button("Stash and \(action ?? "Continue")") { broker.answer(true) }
            Button("Cancel", role: .cancel) { broker.answer(false) }
        } message: {
            Text("Local changes are in the way. Wye can set them aside in a stash, "
                 + "\(action?.lowercased() ?? "go ahead"), and put them back afterwards.")
        }
    }

    private var title: LocalizedStringKey {
        if let repository { "Stash Your Local Changes in “\(repository)”?" } else { "Stash Your Local Changes?" }
    }
}

private struct RemoteControls: ViewModifier {
    @Bindable var model: RepositoryModel

    /// In the history's Edit, the bar is about the commits being
    /// selected, as the bars of iOS's own lists are.
    private var isSelectingCommits: Bool {
        model.selection?.historyScope != nil && model.history.isSelectingSeveral
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if let activity = model.remotes.activity {
                        // Clear of the rounded ends of the bar's capsule,
                        // which would otherwise crowd the circle.
                        RemoteActivityView(activity: activity) { model.cancelRemoteOperation() }
                            .padding(.horizontal, 6)
                    }
                    if isSelectingCommits {
                        SelectedCommitsBar(model: model)
                    } else {
                        RemoteButtons(model: model, parts: [.fetch, .pull, .push, .more])
                    }
                }
            }
        #else
        // The buttons are in the bar at the top, Pull first. Each is an
        // item of its own, for the bar to move
        // into its overflow from the end when there is no room. The bar
        // at the bottom is there only while it has something to show: a
        // running operation, or what can be done with the selected commits.
        content
            .toolbar {
                if !isSelectingCommits {
                    ToolbarItem(placement: .primaryAction) {
                        RemoteButtons(model: model, parts: [.pull])
                    }
                    ToolbarItem(placement: .primaryAction) {
                        RemoteButtons(model: model, parts: [.push])
                    }
                    ToolbarItem(placement: .primaryAction) {
                        RemoteButtons(model: model, parts: [.fetch])
                    }
                    ToolbarItem(placement: .primaryAction) {
                        RemoteButtons(model: model, parts: [.more])
                    }
                }
            }
            .remoteStatusBar(isShown: model.remotes.activity != nil || isSelectingCommits) {
                if let activity = model.remotes.activity {
                    RemoteActivityView(activity: activity) { model.cancelRemoteOperation() }
                }
                if isSelectingCommits {
                    SelectedCommitsBar(model: model)
                }
            }
        #endif
    }
}

private struct RemoteDialogs: ViewModifier {
    @Bindable var model: RepositoryModel

    func body(content: Content) -> some View {
        @Bindable var remotes = model.remotes
        let credentials = model.remotes.credentials
        content
            .credentialPrompts(credentials)
            .sheet(isPresented: $remotes.isManagingRemotes) {
                RemoteListSheet(model: model)
            }
            .remoteSheets(model)
            .confirmationDialog(
                forcePushTitle, isPresented: $remotes.isConfirmingForcePush, titleVisibility: .visible
            ) {
                Button("Force Push", role: .destructive) {
                    Task { await model.push(force: true) }
                }
            } message: {
                Text(forcePushMessage)
            }
            .autostashQuestion(model.remotes.autostash)
    }

    private var forcePushTitle: String {
        "Force push “\(model.currentBranch?.name ?? "this branch")”?"
    }

    private var forcePushMessage: String {
        let upstream = model.currentBranch?.upstream?.name ?? "the remote branch"
        return "Commits on \(upstream) that are not on this branch will be lost. "
            + "Wye refuses if \(upstream) changed since the last fetch."
    }
}

/// The history's part of the toolbar's More menu, while it is on screen:
/// filter it, choose its order and look, and apply a patch.
private struct HistoryMoreItems: View {
    var model: RepositoryModel

    var body: some View {
        Section {
            HistoryFilterMenu(model: model, search: model.history.search)
            HistoryViewOptions()
        }
        Section {
            Button("Apply Patch…", systemImage: "doc.badge.plus") { model.history.requests.isImportingPatch = true }
                .disabled(model.snapshot?.state ?? .clean != .clean)
        }
    }
}

private struct RemoteButtons: View {
    var model: RepositoryModel
    /// Which of the buttons, in their order.
    var parts: [Part]

    enum Part {
        case fetch, pull, push, more
    }

    @Environment(\.openURL) private var openURL

    private var isBusy: Bool { model.isTransferring }
    private var upstream: Branch.Upstream? { model.currentBranch?.upstream }

    var body: some View {
        ForEach(parts, id: \.self) { part in
            switch part {
            case .fetch: fetchButton
            case .pull: pullButton
            case .push: pushButton
            case .more: moreMenu
            }
        }
    }

    private var fetchButton: some View {
        Button("Fetch", systemImage: "arrow.down.circle.dotted") {
            if Platform.isOptionClick {
                model.remotes.sheet = .fetchOptions
            } else {
                Task { await model.fetch() }
            }
        }
        .disabled(isBusy || !model.hasRemotes)
        .contextMenu { fetchMenu }
        .help("Fetch from every remote, removing remote branches that were deleted. Option-click for options.")
    }

    private var pullButton: some View {
        Button("Pull", systemImage: "square.and.arrow.down") {
            // Straight away only where there is an upstream to pull;
            // without one the sheet is where a branch is chosen.
            if Platform.isOptionClick, upstream != nil {
                Task { await model.pull() }
            } else {
                model.choosePull()
            }
        }
        .remoteCount(upstream?.behind ?? 0)
        .disabled(isBusy || model.headBranchName == nil || !model.hasRemotes)
        .contextMenu { pullMenu(upstream) }
        .help(pullHelp(upstream))
    }

    private var pushButton: some View {
        Button("Push", systemImage: "square.and.arrow.up") {
            if Platform.isOptionClick {
                Task { await model.push() }
            } else {
                model.choosePush()
            }
        }
        .remoteCount(upstream?.ahead ?? 0)
        .disabled(isBusy || model.currentBranch == nil || !model.hasRemotes)
        .contextMenu { pushMenu(upstream) }
        .help(pushHelp(upstream))
    }

    private var moreMenu: some View {
        Menu("More", systemImage: "ellipsis") {
            if model.selection?.historyScope != nil {
                HistoryMoreItems(model: model)
            }
            Section {
                Button("Fetch…", systemImage: "arrow.down.circle.dotted") { model.remotes.sheet = .fetchOptions }
                    .disabled(isBusy || !model.hasRemotes)
                Button("Pull…", systemImage: "square.and.arrow.down") { model.choosePull() }
                    .disabled(isBusy || model.headBranchName == nil || !model.hasRemotes)
                Button("Sync", systemImage: "arrow.up.arrow.down") { Task { await model.sync() } }
                    .disabled(isBusy || upstream == nil)
                    .help("Pull, then push")
                Button("Push…", systemImage: "square.and.arrow.up") { model.choosePush() }
                    .disabled(isBusy || !model.hasRemotes || model.snapshot?.branches.isEmpty != false)
                Button("Force Push…", systemImage: "exclamationmark.arrow.triangle.2.circlepath") {
                    model.remotes.isConfirmingForcePush = true
                }
                .disabled(isBusy || upstream == nil)
            }
            Section {
                if let remote = model.defaultRemoteName {
                    Button("Push All Tags to \(remote)", systemImage: "tag") {
                        Task { await model.pushAllTags(to: remote) }
                    }
                    .disabled(isBusy || model.snapshot?.tags.isEmpty != false)
                    if let url = model.webURL(forRemote: remote) {
                        Button("Open \(remote) on Web", systemImage: "safari") { openURL(url) }
                    }
                }
                Button("Remotes…", systemImage: "server.rack") {
                    model.remotes.isManagingRemotes = true
                }
            }
            Section {
                Button("Add Submodule…", systemImage: "shippingbox") {
                    model.nested.sheet = .addSubmodule
                }
                .disabled(model.repository.isBare)
            }
        }
        .help("Filter and arrange the history; pull, fetch and push with options, sync, force push, tags, remotes and submodules")
    }

    @ViewBuilder
    private var fetchMenu: some View {
        Button("Fetch…", systemImage: "slider.horizontal.3") { model.remotes.sheet = .fetchOptions }
        ForEach(model.remoteNames, id: \.self) { remote in
            Button("Fetch \(remote)") {
                Task { await model.fetch(remote: remote, prune: true, tags: .automatic) }
            }
        }
    }

    @ViewBuilder
    private func pullMenu(_ upstream: Branch.Upstream?) -> some View {
        Button("Pull…", systemImage: "slider.horizontal.3") { model.choosePull() }
        Button("Pull Now", systemImage: "square.and.arrow.down") { Task { await model.pull() } }
            .disabled(upstream == nil)
        ForEach(PullMode.allCases, id: \.self) { mode in
            Button("Pull by \(mode.title)") { Task { await model.pull(mode: mode) } }
                .disabled(upstream == nil)
        }
        Button("Sync", systemImage: "arrow.up.arrow.down") { Task { await model.sync() } }
            .disabled(upstream == nil)
    }

    @ViewBuilder
    private func pushMenu(_ upstream: Branch.Upstream?) -> some View {
        Button("Push…", systemImage: "slider.horizontal.3") { model.choosePush() }
        Button("Push Now", systemImage: "square.and.arrow.up") { Task { await model.push() } }
            .disabled(model.currentBranch == nil)
        Button("Force Push…", systemImage: "exclamationmark.arrow.triangle.2.circlepath") {
            model.remotes.isConfirmingForcePush = true
        }
        .disabled(upstream == nil)
    }

    private func pullHelp(_ upstream: Branch.Upstream?) -> String {
        guard let upstream else {
            return "Pull a remote branch into the current one, which has no upstream. Shows what will be pulled first."
        }
        let what = upstream.behind == 0
            ? "Pull from \(upstream.name)."
            : "Pull \(upstream.behind) \(upstream.behind == 1 ? "commit" : "commits") from \(upstream.name)."
        return what + " Shows what will be pulled first; Option-click to pull straight away."
    }

    private func pushHelp(_ upstream: Branch.Upstream?) -> String {
        let choice = " Shows what will be pushed first; Option-click to push straight away."
        guard let upstream else { return "Publish the current branch and make it track the remote branch." + choice }
        let what = upstream.ahead == 0
            ? "Push to \(upstream.name)."
            : "Push \(upstream.ahead) \(upstream.ahead == 1 ? "commit" : "commits") to \(upstream.name)."
        return what + choice
    }
}

/// The running network operation: what it is, how far it has got, and a
/// button to stop it.
struct RemoteActivityView: View {
    var activity: RemoteOperations.Activity
    var cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let fraction = activity.progress?.fractionCompleted {
                ProgressView(value: fraction)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(activity.title)
                    .font(.caption.weight(.medium))
                if let progress = activity.progress {
                    Text(progress.summary)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Button("Cancel", systemImage: "xmark.circle.fill", action: cancel)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Stop \(activity.title.lowercased())")
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

extension TransferProgress {
    /// "Receiving objects 120 of 300", for the activity indicator.
    var summary: String {
        let name = switch phase {
        case .connecting: "Connecting"
        case .receivingObjects: "Receiving objects"
        case .resolvingDeltas: "Resolving deltas"
        case .countingObjects: "Counting objects"
        case .sendingObjects: "Sending objects"
        case .checkingOut: "Checking out files"
        }
        guard total > 0 else { return name }
        var text = "\(name) \(completed.formatted()) of \(total.formatted())"
        if bytes > 0 {
            text += ", " + bytes.formatted(.byteCount(style: .file))
        }
        return text
    }
}
