import GitKit
import SwiftUI

/// A repository window: sidebar, a list for what the sidebar selects, and the
/// detail of what that list selects.
struct RepositoryView: View {
    @Bindable var model: RepositoryModel
    var close: () -> Void

    @Environment(WindowActions.self) private var actions: WindowActions?
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Whether the detail is open on the right, on macOS.
    @SceneStorage("showsDetail") private var showsDetail = true
    #if os(macOS)
    /// The list's width beside the detail, which the divider between them
    /// sets. One width for every window and tab, so that the list does not
    /// jump from one to the next.
    @AppStorage(DetailSplitWidths.listWidthKey) private var listWidth = Double(DetailSplitWidths.defaultListWidth)
    #endif

    var body: some View {
        columns
            .focusedSceneValue(model)
            .opensCommitWindows(model)
            .diffSupport(model)
            .repositoryWindowServices(model)
            .branchingSheets(model)
            .remoteDialogs(for: model)
            .fileRequestDialogs(model)
            .nestedDialogs(model)
            .hostingDialogs(model)
            .commitNotePresenters(model)
            .rebasePresenters(model)
            .background {
                // The sidebar's menus ask for them too, so they do not wait
                // for the history to be on screen; on a view of their own,
                // whose file dialogs then take no others' place.
                Color.clear.commitActionPresenters(model)
            }
            .task {
                await model.refresh()
            }
            .task {
                // Until the window closes or shows another repository.
                await model.watchForChanges()
            }
            .task(id: HistoryKey(
                selection: model.selection, referenceCommit: model.commitToReveal, isRead: model.snapshot != nil
            )) {
                // One after the other, so the reveal reads the history shown.
                if let scope = model.selection?.historyScope {
                    await model.history.show(scope)
                }
                await model.revealSelectedReference()
                // A reopened window's commit, once its history is shown.
                await model.restoreSelectedCommit()
                // Otherwise the checked-out branch's, where the detail sits
                // beside the list: on an iPhone it would cover the list.
                if sizeClass != .compact {
                    await model.selectHeadOnOpening()
                }
            }
    }

    /// The sidebar, the list, and the detail of what it selects. On macOS
    /// the detail can be closed, with the toolbar's button and
    /// View ▸ Hide Details, which a split view's last column cannot be; so
    /// the list and the detail share the split view's detail column, where
    /// the list keeps its width and the detail takes up a change in the
    /// window's. See `DetailSplit`.
    @ViewBuilder
    private var columns: some View {
        #if os(macOS)
        NavigationSplitView {
            sidebar
        } detail: {
            DetailSplit(showsDetail: showsDetail, listWidth: $listWidth) {
                list
                    // On a view over the list: its button then follows
                    // the list's own, last before the search field, where
                    // the open detail has always had it.
                    .overlay {
                        Color.clear
                            .allowsHitTesting(false)
                            .toolbar {
                                ToolbarItem(placement: .primaryAction) { detailToggle }
                            }
                    }
            } detail: {
                detail
            }
            .modifier(notices(inLastColumn: true))
        }
        .focusedSceneValue(\.detailVisibility, $showsDetail)
        #else
        NavigationSplitView {
            sidebar
        } content: {
            list
                .navigationSplitViewColumnWidth(min: 320, ideal: 500)
                // The list cannot tell from its own size class, which is
                // compact beside the other columns too.
                .environment(\.showsColumnsSideBySide, sizeClass != .compact)
        } detail: {
            detail
                .modifier(notices(inLastColumn: true))
        }
        #endif
    }

    #if os(macOS)
    private var detailToggle: some View {
        Button {
            showsDetail.toggle()
        } label: {
            Label(showsDetail ? "Hide Details" : "Show Details", systemImage: "sidebar.right")
        }
        .help(showsDetail ? "Hide the details on the right" : "Show the details on the right")
    }
    #endif

    private var sidebar: some View {
        SidebarView(model: model)
            .modifier(notices(inLastColumn: false))
            // Opens at its narrowest, which still shows “Working Copy” whole.
            .navigationSplitViewColumnWidth(min: 170, ideal: 170, max: 380)
            #if os(iOS)
            // Beside the other columns the list's bar names the repository,
            // so the sidebar's does not say it again. On an iPhone the
            // sidebar is a screen of its own, and its title is the name.
            .toolbar(removing: sizeClass == .compact ? nil : .title)
            #endif
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("Repositories", systemImage: "square.grid.2x2", action: close)
                        .help("Show all repositories")
                }
            }
    }

    private var list: some View {
        content
            .modifier(notices(inLastColumn: false))
            // The window stands for the repository's folder: on macOS the
            // title gets the folder's icon, to drag, and a menu of the
            // folders that enclose it.
            .navigationDocument(model.repository.url)
            // On the list's column, so it shows whatever the sidebar selects.
            .remoteControls(for: model)
            .undoControls(for: model)
    }

    /// What the history on screen depends on: the sidebar's selection and,
    /// for a branch, tag or stash, the commit it points at, which one selected
    /// inside an operation gets only once the refresh after it lists it; and
    /// whether the repository has been read, which says what is checked out.
    private struct HistoryKey: Hashable {
        var selection: SidebarItem?
        var referenceCommit: OID?
        var isRead = false
    }

    /// The strip of notices, at the top of the split view's last column
    /// where the columns sit side by side: on the Mac that is the list and
    /// the detail together. It stands there below the toolbar. Over the
    /// whole split view, which reaches up to the top of the window, it
    /// stood under the toolbar, whose buttons it hid and which kept the
    /// clicks meant for its own. On an iPhone one column fills the screen
    /// under its own bar, so each carries the strip below that bar.
    ///
    /// The window's own notices show too: adding or opening another
    /// repository can fail while this one is on screen.
    private func notices(inLastColumn: Bool) -> NoticeStripModifier {
        NoticeStripModifier(
            center: model.notices, model: model, also: actions?.notices,
            isShown: inLastColumn || sizeClass == .compact
        )
    }

    @ViewBuilder
    private var content: some View {
        switch model.selection {
        case .workingCopy:
            WorkingCopyView(model: model)
        case .history, .stashes, .branch, .remoteBranch, .tag, .stash:
            HistoryView(model: model)
        case .reflog:
            ReflogView(model: model)
        case .submodule(let name):
            SubmoduleView(model: model, name: name)
        case .worktree(let name):
            WorktreeView(model: model, name: name)
        case .pullRequests:
            PullRequestListView(model: model)
        case nil:
            ContentUnavailableView("Nothing Selected", systemImage: "sidebar.left")
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.selection {
        case .workingCopy:
            WorkingCopyDetailView(model: model)
        case .history, .stashes, .branch, .remoteBranch, .tag, .stash:
            CommitDetailView(model: model, commitID: model.history.selection)
        case .reflog:
            CommitDetailView(model: model, commitID: model.history.reflog.selectedCommit, emptyTitle: "No Entry Selected")
        case .pullRequests:
            PullRequestDetailView(model: model)
        case .submodule, .worktree, nil:
            Color.clear
        }
    }
}

extension EnvironmentValues {
    /// Whether the repository's columns are on screen together, as on an
    /// iPad, rather than one at a time, as on an iPhone.
    @Entry var showsColumnsSideBySide = false
}
