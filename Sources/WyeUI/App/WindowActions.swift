import GitKit
import SwiftUI

/// What the menu bar can ask of one window apart from its repository: the
/// sheets for adding and cloning repositories, quick open, and closing the
/// repository. A window publishes it as a focused value so the commands act
/// on the front window.
@MainActor
@Observable
final class WindowActions {
    var isAddingRepository = false
    var isCloning = false
    var isCreatingRepository = false
    /// The activity log, as a sheet where there are no other windows.
    var isShowingActivity = false
    /// Pull All's sheet, which starts pulling as it appears.
    var isPullingAll = false
    /// The address the clone sheet starts with, from a `wye://clone` link.
    var cloneAddress = ""
    /// Folders handed to the window that hold no repository, while it asks
    /// whether to create one in each.
    var newRepositoryOffer: NewRepositoryOffer?
    /// Quick open on screen, and what it is choosing for.
    var quickOpen: QuickOpenPurpose?
    /// What went wrong in the window apart from its repository.
    let notices = NoticeCenter()
    /// Pushes and pulls started from the list of repositories, whose
    /// sheets and prompts the window shows whatever it turns to meanwhile.
    let transfers = ListTransfers()

    /// Set by the window: open a repository in it, and go back to the list.
    var open: (RepositoryBookmark) -> Void = { _ in }
    var close: () -> Void = {}

    /// What quick open chose, acted on once its sheet is gone, so a sheet it
    /// leads to does not try to appear while the first is leaving.
    fileprivate var chosen: (item: QuickOpenItem, purpose: QuickOpenPurpose, inNewTab: Bool)?

    /// Adds the picked folders, opening the repository when there is just
    /// one, unless told not to, and putting them in `group` when they were
    /// dropped on one. A folder that holds no repository is not a failure:
    /// the window asks whether to create one in it. Returns the
    /// repositories added before any folder failed.
    @discardableResult
    func add(
        _ urls: [URL], to library: RepositoryLibrary, opening: Bool = true, group: RepositoryGroup.ID? = nil
    ) -> [RepositoryBookmark] {
        var added: [RepositoryBookmark] = []
        var plain: [URL] = []
        do {
            // Only folders: a dragged row of the list itself is not one to add.
            for url in urls where url.isFileURL {
                do {
                    added.append(try library.add(url))
                } catch LibraryError.notARepository(_, isFolder: true) {
                    // As it was handed over, with the permission it came with.
                    plain.append(url)
                }
            }
        } catch {
            notices.post(error, during: "Add Repository")
        }
        if group != nil {
            library.move(added.map(\.id), to: group)
        }
        let opens = opening && urls.count == 1
        if opens, let bookmark = added.first {
            open(bookmark)
        }
        if !plain.isEmpty {
            newRepositoryOffer = NewRepositoryOffer(folders: plain, opens: opens, group: group)
        }
        return added
    }

    /// Creates a repository in each folder of an offer the user took up,
    /// then lists and opens them as `add` would have, had they held one.
    func create(_ offer: NewRepositoryOffer, in library: RepositoryLibrary) async {
        var created: [RepositoryBookmark] = []
        for folder in offer.folders {
            let entry = ActivityLog.shared.begin("Create Repository", repository: folder.lastPathComponent)
            do {
                created.append(try await library.createRepository(in: folder))
                ActivityLog.shared.finish(entry, error: nil)
            } catch {
                ActivityLog.shared.finish(entry, error: error)
                notices.post(error, during: "Create Repository")
            }
        }
        if offer.group != nil {
            library.move(created.map(\.id), to: offer.group)
        }
        if offer.opens, let bookmark = created.first {
            open(bookmark)
        }
    }
}

extension View {
    /// Publishes a window's actions to the menu bar and shows the sheets
    /// they ask for. `model` is the repository the window shows, if any.
    func windowActions(_ actions: WindowActions, model: RepositoryModel?) -> some View {
        modifier(WindowActionsPresenter(actions: actions, model: model))
    }
}

private struct WindowActionsPresenter: ViewModifier {
    @Bindable var actions: WindowActions
    var model: RepositoryModel?

    @Environment(RepositoryLibrary.self) private var library
    @Environment(\.openWindow) private var openWindow
    @State private var pullAll = PullAllModel()

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(actions)
            .environment(actions)
            .sheet(isPresented: $actions.isCloning, onDismiss: { actions.cloneAddress = "" }) {
                CloneSheet(initialAddress: actions.cloneAddress) { actions.open($0) }
            }
            .background {
                // On views of their own: one view takes one sheet of each kind.
                Color.clear
                    .sheet(isPresented: $actions.isCreatingRepository) {
                        NewRepositorySheet { actions.open($0) }
                    }
                Color.clear
                    .sheet(isPresented: $actions.isShowingActivity) {
                        ActivityView(showsDone: true)
                    }
                Color.clear
                    .sheet(isPresented: $actions.isPullingAll) {
                        PullAllSheet(model: pullAll) { actions.open($0) }
                            .environment(library)
                            .onAppear { pullAll.start(library.listedBookmarks) }
                    }
                ListTransferPresenter(transfers: actions.transfers, notices: actions.notices)
                // An alert, not a confirmation dialog: the question comes of
                // a folder picked, dropped or opened from elsewhere, with no
                // control in the window for iOS to hang a dialog on.
                Color.clear
                    .alert(
                        actions.newRepositoryOffer?.title ?? "",
                        isPresented: Binding {
                            actions.newRepositoryOffer != nil
                        } set: {
                            if !$0 { actions.newRepositoryOffer = nil }
                        },
                        presenting: actions.newRepositoryOffer
                    ) { offer in
                        Button(offer.button) {
                            Task { await actions.create(offer, in: library) }
                        }
                        .keyboardShortcut(.defaultAction)
                        Button("Cancel", role: .cancel) {}
                    } message: { offer in
                        Text(offer.message)
                    }
            }
            .fileImporter(isPresented: $actions.isAddingRepository, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): actions.add([url], to: library)
                case .failure(let failure): actions.notices.post(failure)
                }
            }
            .sheet(item: $actions.quickOpen, onDismiss: goToChosen) { purpose in
                QuickOpenView(
                    purpose: purpose,
                    currentBranch: model?.headBranchName,
                    items: QuickOpenItem.items(
                        for: purpose, snapshot: model?.snapshot, repositories: library.listedBookmarks,
                        currentRepository: model?.id
                    )
                ) { item, inNewTab in
                    actions.chosen = (item, purpose, inNewTab)
                    actions.quickOpen = nil
                }
            }
    }

    private func goToChosen() {
        guard let (item, purpose, inNewTab) = actions.chosen else { return }
        actions.chosen = nil
        switch (item.target, purpose) {
        case (.repository(let bookmark), _):
            if inNewTab, Platform.opensRepositoriesBeside {
                // The new window picks the repository up as it appears.
                library.openInNextWindow = bookmark.id
                Platform.openAsTab { openWindow(id: WyeScene.windowID) }
            } else if bookmark.id != model?.id {
                actions.open(bookmark)
            }
        case (.command(let command), _):
            command.run(model: model, window: actions)
        case (.branch(let name), .merge), (.remoteBranch(let name), .merge), (.tag(let name), .merge):
            model?.present(.merge(name))
        case (.branch(let name), .rebase), (.remoteBranch(let name), .rebase):
            model?.present(.rebase(onto: name))
        case (.branch(let name), _):
            model?.selection = .branch(name)
        case (.remoteBranch(let name), _):
            model?.selection = .remoteBranch(name)
        case (.tag(let name), _):
            model?.selection = .tag(name)
        }
    }
}

/// The Push or Pull sheet of a repository pushed or pulled from the list,
/// and what the pushes and pulls under way ask: for credentials, and
/// whether to stash local changes in a pull's way. On the window, so they
/// stay while it turns to a repository and back.
private struct ListTransferPresenter: View {
    @Bindable var transfers: ListTransfers
    var notices: NoticeCenter

    @Environment(RepositoryLibrary.self) private var library

    var body: some View {
        Color.clear
            .sheet(item: $transfers.choosing) { choice in
                let repository = choice.repository
                switch choice.kind {
                case .push:
                    PushSheet(model: repository, branch: nil) { request in
                        Task { await transfers.run(request, on: repository, in: library, notices: notices) }
                    }
                case .pull:
                    PullSheet(model: repository) { pull in
                        Task { await transfers.run(pull, on: repository, in: library, notices: notices) }
                    }
                }
            }
        ForEach(transfers.running) { repository in
            Color.clear
                .credentialPrompts(repository.remotes.credentials)
                .autostashQuestion(repository.remotes.autostash, in: repository.name)
        }
    }
}
