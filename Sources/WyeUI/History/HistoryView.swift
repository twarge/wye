import GitKit
import SwiftUI
import TipKit

/// The list of commits for whatever the sidebar selects.
struct HistoryView: View {
    @Bindable var model: RepositoryModel
    @State private var isCreatingBranch = false
    /// Whether the list has been built and its rows laid out. Until then
    /// it holds only its first rows and no spinner: a list on the Mac
    /// creates every row it is built with, where it only measures those
    /// added to it later. Built with all the commits read so far it takes
    /// a millisecond for each to appear, every time the sidebar comes back
    /// to it, and the spinner at its end, on screen until the rows above it
    /// have their heights, reads pages nobody scrolled to.
    @State private var isBuilt = Platform.listRowsBuiltFirst == nil
    /// Whether the list has been scrolled to a commit since it was made:
    /// it then stays there, and is not scrolled back to where it was left.
    @State private var arrival = Arrival()
    /// The most rows the list holds while it goes back to where it was
    /// left: those down to the commit that was at its top, and a window's
    /// worth below. A list scrolled to a row lays out every row it holds,
    /// and the history may hold thousands by then; the rest follow once it
    /// is there, and are only measured.
    @State private var rowsWhileGoingBack: Int?
    @FocusState private var isSearchFocused: Bool
    @Environment(\.openCommitWindow) private var openCommitWindow
    /// Compact, rows are on two lines and have no columns to name.
    @Environment(\.horizontalSizeClass) private var sizeClass
    #if os(iOS)
    @Environment(\.showsColumnsSideBySide) private var showsColumnsSideBySide

    /// Whether the search field is a button in the list's bar, which opens
    /// into the field. Beside the other columns the field would otherwise
    /// have a row of its own under that bar. A filter is a token in the
    /// field, so the field keeps its row while there is one: the button
    /// alone would not say the list is filtered. With the list alone on
    /// screen the field is at the bottom, within reach.
    private var minimizesSearch: Bool {
        showsColumnsSideBySide && model.history.search.filters.isEmpty
    }
    #endif

    private var preferences: HistoryPreferences { .shared }

    var body: some View {
        @Bindable var history = model.history
        @Bindable var search = history.search
        ScrollViewReader { proxy in
            List(selection: $history.listSelection) {
                TipView(DragCommitTip())
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
                if search.isActive {
                    // Matches are rarely next to each other, so the graph would
                    // only mislead: results are plain rows in the history's order.
                    ForEach(search.results) { commit in
                        SearchResultRow(commit: commit, labels: model.refLabels[commit.id] ?? [],
                                        columns: columns,
                                        isHead: commit.id == headID, hasNote: history.notes.hasNote(commit.id),
                                        checks: model.checks.statuses[commit.id])
                            .tag(commit.id)
                            .checksOutOnDoubleTap { activate(commit.id) }
                            .draggable(drag(for: commit))
                    }
                    if !search.isComplete {
                        SearchProgressRow(examined: search.examined)
                            .listRowSeparator(.hidden)
                            .selectionDisabled()
                            .task(id: search.results.count) {
                                await search.loadMore()
                            }
                    }
                } else if sizeClass != .compact {
                    // The header stays at the top as the rows scroll under it.
                    Section {
                        commitRows(history)
                    } header: {
                        HistoryColumnHeader(columns: columns, leading: rowLeading)
                            .textCase(nil)
                            #if os(macOS)
                            // A section header takes no row insets on the
                            // Mac, though it has the rows' margins: as padding.
                            .padding(.leading, Self.rowInsets.leading)
                            .padding(.trailing, Self.rowInsets.trailing)
                            #else
                            .listRowInsets(Self.rowInsets)
                            #endif
                    }
                } else {
                    commitRows(history)
                }
            }
            #if os(macOS)
            .contextMenu(forSelectionType: OID.self) { ids in
                selectionMenu(ids)
            } primaryAction: { ids in
                if ids.count == 1, let id = ids.first { activate(id) }
            }
            #else
            // A primary action here would take over a tap, which selects:
            // the rows take a double tap themselves, see `checksOutOnDoubleTap`.
            .contextMenu(forSelectionType: OID.self) { ids in
                selectionMenu(ids)
            }
            #endif
            // Pulling the history down fetches: what is new is on the
            // remotes. A fetch reads the repository again afterwards, which
            // also catches changes on disk that iOS did not report.
            .refreshable {
                model.checks.reload()
                if model.hasRemotes, !model.isTransferring {
                    await model.fetch()
                } else {
                    await model.refresh()
                }
            }
            #if os(macOS)
            // Edit ▸ Copy while the list has focus: the selected commits' hashes.
            // Not on an iPad, though iOS 27 has `copyable` too: a tap there
            // selects a commit without giving the list the keyboard, so
            // Copy never reaches it.
            .copyable(copiedHashes)
            #endif
            .onChange(of: ScrollRequest(target: history.scrollTarget, isBuilt: isBuilt)) {
                // Once the list holds every row: the commit may be past the first.
                guard isBuilt, let target = history.scrollTarget else { return }
                // The commit a window opens with stays where the list was
                // left, when it was left anywhere but at its top.
                if !(history.scrollYieldsToRememberedPlace && arrival.reopensWhereLeft(in: model.viewMemory)) {
                    arrival.hasScrolledToCommit = true
                    withMotion {
                        proxy.scrollTo(HistoryModel.Item.ID.commit(target), anchor: .center)
                    }
                }
                history.didScroll()
            }
            // The list reopens where it was left, whenever the sidebar
            // comes back to it and when its window opens again: on the
            // commit that was at its top.
            .remembersScroll(
                from: {
                    if arrival.reopensWhereLeft(in: model.viewMemory) {
                        // No more than it was built with, until it is
                        // known how many it takes.
                        rowsWhileGoingBack = Platform.listRowsBuiltFirst ?? HistoryModel.firstPageSize
                    }
                    return model.viewMemory.mark(for: .history)
                },
                isReady: isBuilt, isRecording: !search.isActive,
                rows: history.items.count, anchors: anchors(proxy),
                prepare: { mark in
                    guard await model.history.readOn(for: mark), let name = mark.anchor?.name,
                          let id = HistoryModel.Item.ID(name: name),
                          let index = model.history.items.firstIndex(where: { $0.id == id }) else { return false }
                    rowsWhileGoingBack = index + 1 + HistoryModel.firstPageSize
                    return true
                },
                isSuperseded: { arrival.hasScrolledToCommit || model.history.search.isActive },
                arrived: { rowsWhileGoingBack = nil },
                save: { model.viewMemory.note($0, for: .history) }
            )
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            // Laid out: the rows it was built with reach past the window.
            geometry.containerSize.height > 0 && geometry.contentSize.height > geometry.containerSize.height
        } action: { _, isFilled in
            if isFilled { isBuilt = true }
        }
        .task {
            // With too few rows to fill the window there is nothing to wait
            // for: the rest follow, or the spinner that reads them.
            try? await Task.sleep(for: .milliseconds(300))
            isBuilt = true
        }
        .listStyle(.plain)
        // Rows set their own height; a taller minimum would break the graph's lines.
        .environment(\.defaultMinListRowHeight, 1)
        // For the marks on commits whose checks ran, and their popovers.
        .environment(model.checks)
        .task(id: checkKey) { await followChecks() }
        .overlay {
            if search.isActive {
                if search.isComplete, search.results.isEmpty {
                    ContentUnavailableView.search(text: search.text)
                }
            } else if history.items.isEmpty, history.commitCount != nil {
                if search.filters.isEmpty {
                    ContentUnavailableView("No Commits Yet", systemImage: "clock")
                } else {
                    ContentUnavailableView("No Commits on These Branches", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .searchable(text: $search.text, tokens: Binding {
            search.filters.tokens
        } set: { tokens in
            search.filters = search.filters.keeping(tokens)
        }, prompt: search.field.prompt) { token in
            Label(token.title, systemImage: token.systemImage)
        }
        .searchFocused($isSearchFocused)
        .task(id: model.viewRequests.pending) {
            // Find in History, from the menu bar.
            if model.viewRequests.take(.searchHistory) { isSearchFocused = true }
        }
        .searchScopes($search.field) {
            ForEach(HistoryQuery.Field.allCases) { field in
                Text(field.title).tag(field)
            }
        }
        #if os(iOS)
        // A large title would take back the row the button saves, so the
        // title stays in the bar with it.
        .searchToolbarBehavior(minimizesSearch ? .minimize : .automatic)
        .toolbarTitleDisplayMode(minimizesSearch ? .inline : .automatic)
        #endif
        .task(id: SearchKey(query: search.query, filter: search.filters.commitFilter, scope: history.scope,
                            generation: history.generation)) {
            let query = search.query
            if !query.isEmpty {
                // Wait for a pause in typing before walking the history.
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            await search.search(query, filter: search.filters.commitFilter, in: history.scope, options: history.options)
        }
        .task(id: LayoutKey(layout: preferences.layout, shown: search.filters.shownBranches,
                            hidden: search.filters.hiddenBranches)) {
            await history.apply(preferences.layout, filters: search.filters)
        }
        // A branch or tag shows the full history too, with its commit selected.
        .navigationTitle(model.name)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                // Where selecting several takes Edit, the bar under the
                // list has their actions: see `SelectedCommitsBar`.
                if !Platform.selectsSeveralInEditMode, history.multipleSelection.count > 1 {
                    Menu("\(history.multipleSelection.count) Selected", systemImage: "checklist") {
                        MultipleCommitsMenu(model: model, commits: history.commits(history.multipleSelection))
                    }
                    .help("Act on the selected commits")
                }
                Button("New Branch", image: .branch) { isCreatingBranch = true }
                    .help("Create a branch at the selected commit")
                // Filter and the view options are in the More menu.
            }
            if Platform.selectsSeveralInEditMode {
                ToolbarItem(placement: .primaryAction) {
                    SelectionModeButton()
                }
            }
        }
        // Outside the toolbar, so its button and the list share the mode.
        .selectionMode($history.isSelectingSeveral)
        .onDisappear {
            // Edit is over once the sidebar shows something else.
            history.isSelectingSeveral = false
        }
        .sheet(isPresented: $isCreatingBranch) {
            NewBranchSheet(model: model, startingPoint: history.selection)
        }
        .historyFilterSheets(search)
    }

    /// How the list came to be scrolled where it is, since it was made.
    @MainActor
    private final class Arrival {
        private var reopens: Bool?
        var hasScrolledToCommit = false

        /// Whether the list is to reopen where it was left, away from its
        /// top. Asked of the window's memory once, by whoever asks first:
        /// the commit a window opens with is selected before the list is
        /// ready to be scrolled back, and what the list notes of itself
        /// after that is not where it was left.
        func reopensWhereLeft(in memory: ViewMemory) -> Bool {
            if let reopens { return reopens }
            let answer = memory.mark(for: .history).map { !$0.isAtTop } ?? false
            reopens = answer
            return answer
        }
    }

    /// The history's rows: its headings and commits, and a spinner while
    /// more are read.
    @ViewBuilder
    private func commitRows(_ history: HistoryModel) -> some View {
        ForEach(rows(of: history)) { item in
            switch item {
            case .heading(let date, let grouping, _, let lines):
                HeadingRow(date: date, grouping: grouping, lines: lines, graphWidth: graphWidth)
                    .selectionDisabled()
            case .commit(let row):
                CommitRow(row: row, labels: model.refLabels[row.id] ?? [], graphWidth: graphWidth,
                          showsGraph: preferences.showsGraph, columns: columns,
                          widths: preferences.columnWidths, size: rowSize,
                          isHead: row.id == headID, hasNote: history.notes.hasNote(row.id),
                          checks: model.checks.statuses[row.id],
                          isLost: history.lostCommits.contains(row.id)) {
                    Task { await history.toggleFold(of: row.id) }
                }
                    .tag(row.id)
                    .checksOutOnDoubleTap { activate(row.id) }
                    // Onto a branch in the sidebar, to cherry-pick.
                    .draggable(drag(for: row.commit))
            }
        }
        .listRowInsets(Self.rowInsets)
        .listRowSeparator(.hidden)

        if showsSpinner {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                .selectionDisabled()
                // Runs again as rows arrive, for as long as it stays on screen.
                .task(id: history.items.count) {
                    await history.loadMore()
                }
        }
    }

    /// Whether a spinner follows the rows, which reads more as it comes
    /// on screen.
    private var showsSpinner: Bool {
        // Not while the list goes back to where it was left: what it reads
        // then is read for that.
        isBuilt && rowsWhileGoingBack == nil && !model.history.isComplete && !model.history.items.isEmpty
    }

    /// How the list names its rows for a remembered scroll position: each
    /// by its commit. The platform's list counts its rows from its own
    /// first, which may be a tip or the columns' header, and a spinner may
    /// follow the history's.
    private func anchors(_ proxy: ScrollViewProxy) -> ScrollAnchors {
        func rowsAndLead(in count: Int) -> (rows: [HistoryModel.Item], lead: Int)? {
            let rows = rows(of: model.history)
            let lead = count - rows.count - (showsSpinner ? 1 : 0)
            return lead >= 0 ? (rows, lead) : nil
        }
        return ScrollAnchors(
            name: { index, count in
                guard let (rows, lead) = rowsAndLead(in: count), rows.indices.contains(index - lead) else { return nil }
                return (rows[index - lead].id.name, index - lead + 1)
            },
            index: { name, count in
                guard let id = HistoryModel.Item.ID(name: name), let (rows, lead) = rowsAndLead(in: count),
                      let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
                return index + lead
            },
            reveal: { name in
                guard let id = HistoryModel.Item.ID(name: name),
                      rows(of: model.history).contains(where: { $0.id == id }) else { return false }
                proxy.scrollTo(id, anchor: .top)
                return true
            }
        )
    }

    /// The rows the list holds: all that are read, once it is built and
    /// is where it opens.
    private func rows(of history: HistoryModel) -> [HistoryModel.Item] {
        var limit = rowsWhileGoingBack
        if !isBuilt, let first = Platform.listRowsBuiltFirst {
            limit = min(first, limit ?? first)
        }
        guard let limit, history.items.count > limit else { return history.items }
        return Array(history.items.prefix(limit))
    }

    /// What a row shows beside its summary. The marks for checks have a
    /// column of their own, there once any commit has one to show: a
    /// repository with no checks, or no account to read them, has none.
    private var columns: HistoryColumns {
        var columns = preferences.columns
        columns.checks = preferences.showsChecks && !model.checks.statuses.isEmpty
        return columns
    }

    /// What the marks on commits depend on: asked for again when the
    /// history lists other commits, when an account or a remote comes or
    /// goes, and when a push may have started checks.
    private var checkKey: CheckKey {
        let history = model.history
        let isOn = preferences.showsChecks
        return CheckKey(
            sources: isOn ? model.checkSources.map(\.signature) : [], accounts: AccountChangeCounter.shared.count,
            generation: history.generation, rows: history.items.count,
            results: history.search.isActive ? history.search.results.count : nil, epoch: model.checks.epoch
        )
    }

    /// Asks the hosting services how the checks of the commits listed
    /// stand, and again as the answers age, for as long as the history is
    /// on screen.
    private func followChecks() async {
        let history = model.history, checks = model.checks
        // Not the stashes, nor the lost commits: no hosting service has them.
        let stashes = Set(model.snapshot?.stashes.map(\.id) ?? []).union(history.lostCommits)
        let commits = history.search.isActive ? history.search.results : history.loadedCommits.filter { !stashes.contains($0.id) }
        checks.show(
            commits, tips: Set(model.refLabels.keys).subtracting(stashes),
            sources: preferences.showsChecks ? model.checkSources : []
        )
        while !Task.isCancelled {
            await checks.refresh()
            try? await Task.sleep(for: checks.pollInterval)
        }
    }

    private struct CheckKey: Hashable {
        var sources: [String]
        var accounts: Int
        var generation: Int
        var rows: Int
        var results: Int?
        var epoch: Int
    }

    /// The rows' insets, which the column header shares so its titles
    /// stand over their columns.
    private static let rowInsets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 14)

    /// Where a row's text starts: after the graph and a gap.
    private var rowLeading: CGFloat {
        preferences.showsGraph ? GraphCell.width(forLanes: graphWidth) + 6 : 0
    }

    /// A double-click or double tap on a commit checks it out: the local
    /// branch at it when there is one, as a double-click on that branch in
    /// the sidebar does, and otherwise the commit with HEAD detached, as
    /// Check Out in its menu does. With Option held it opens the commit in
    /// a window of its own instead, where there are windows to open. A
    /// stash is not checked out: it is no place to work from.
    private func activate(_ id: OID) {
        if Platform.isOptionClick, let openCommitWindow {
            openCommitWindow(id)
            return
        }
        guard !model.isBusy, !model.history.isSelectingSeveral, stash(at: id) == nil else { return }
        let head = model.snapshot?.head
        // On a branch at this commit already: there is nothing to do. With
        // HEAD detached here, a branch at the commit is still checked out.
        if id == headID, head?.branchName != nil { return }
        if let branch = RepositoryModel.branchToCheckOut(
            at: id, among: model.snapshot?.branches ?? [], main: model.interface.review?.base
        ) {
            Task { await model.checkOutBranch(branch.id) }
        } else if id != headID {
            Task { await model.checkOutCommit(id) }
        }
    }

    /// The context menu for the commits it was opened on: one commit's
    /// actions, or those for several, then what the rows show. Opened on
    /// no commit, it has all the ways the history is shown.
    @ViewBuilder
    private func selectionMenu(_ ids: Set<OID>) -> some View {
        let commits = model.history.commits(ids)
        if commits.count == 1, let stash = commits.first.flatMap({ stash(at: $0.id) }) {
            // A stash's commit is the stash: what a commit's menu offers
            // would treat it as a merge of the commits it is kept in.
            StashMenu(model: model, stash: stash)
            Section {
                HistoryRowOptions()
                HistoryGroupingPicker()
            }
        } else if commits.count == 1, let commit = commits.first {
            CommitActionsMenu(model: model, commit: commit)
            Section {
                HistoryRowOptions()
                HistoryGroupingPicker()
            }
        } else if commits.count > 1 {
            MultipleCommitsMenu(model: model, commits: commits)
            Section {
                HistoryRowOptions()
                HistoryGroupingPicker()
            }
        } else {
            HistoryViewOptions()
        }
    }

    /// What Copy puts on the clipboard: the selected commits' hashes, a line
    /// each, newest first, as Copy Hashes does.
    private var copiedHashes: [String] {
        let commits = model.history.commits(model.history.listSelection)
        return commits.isEmpty ? [] : [commits.map(\.id.hex).joined(separator: "\n")]
    }

    private var graphWidth: Int {
        preferences.showsGraph ? model.history.graphWidth : 0
    }

    private var rowSize: HistoryPreferences.RowSize {
        Platform.choosesHistoryRowSize ? preferences.rowSize : .regular
    }

    /// The commit to scroll to, and whether the list holds it yet.
    private struct ScrollRequest: Equatable {
        var target: OID?
        var isBuilt: Bool
    }

    /// What a search depends on: it runs again when any of these changes.
    private struct SearchKey: Hashable {
        var query: HistoryQuery
        var filter: HistoryFilter
        var scope: HistoryScope
        var generation: Int
    }

    /// What the history's walk depends on beyond its scope.
    private struct LayoutKey: Hashable {
        var layout: HistoryLayout
        var shown: [String]
        var hidden: [String]
    }

    private var headID: OID? { model.snapshot?.head.target }

    /// The stash a commit of the history is, if it is one.
    private func stash(at id: OID) -> Stash? {
        model.snapshot?.stashes.first { $0.id == id }
    }

    /// A dragged commit carries the whole selection when it is part of it:
    /// hashes for the sidebar, a patch file for anywhere outside the window.
    private func drag(for commit: Commit) -> CommitDrag {
        let selected = model.history.listSelection
        guard selected.count > 1, selected.contains(commit.id) else {
            return CommitDrag(repository: model.repository, commits: [commit])
        }
        return CommitDrag(repository: model.repository, commits: model.history.commits(selected))
    }

    private var subtitle: String {
        let search = model.history.search
        if model.history.isSelectingSeveral {
            // In Edit: how many the bar's buttons would act on.
            let count = model.history.listSelection.count
            return count == 0 ? "Select Commits" : "\(count.formatted()) Selected"
        }
        if search.isActive {
            let count = search.results.count
            let found = "\(count.formatted()) \(count == 1 ? "Result" : "Results")"
            return search.isComplete ? found : "Searching… (\(found))"
        }
        guard let count = model.history.commitCount else { return "History" }
        return "History (\(count.formatted()) \(count == 1 ? "Commit" : "Commits"))"
    }
}

private struct HeadingRow: View {
    var date: Date
    var grouping: HistoryPreferences.Grouping
    var lines: [CommitGraph.Line]
    var graphWidth: Int

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
            .padding(.leading, graphWidth > 0 ? GraphCell.width(forLanes: graphWidth) + 6 : 0)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                if graphWidth > 0 {
                    GraphCell(passing: lines, width: graphWidth)
                }
            }
    }

    private var title: String {
        switch grouping {
        case .day:
            date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        case .week:
            "Week of " + (Calendar.current.dateInterval(of: .weekOfYear, for: date)?.start ?? date)
                .formatted(.dateTime.day().month(.wide).year())
        case .month, .none:
            date.formatted(.dateTime.month(.wide).year())
        }
    }
}

private struct CommitRow: View {
    var row: HistoryModel.Row
    var labels: [RefLabel]
    var graphWidth: Int
    var showsGraph: Bool
    var columns: HistoryColumns
    var widths: HistoryColumnWidths
    var size: HistoryPreferences.RowSize
    /// `HEAD`'s commit is bold, in place of a badge.
    var isHead = false
    var hasNote = false
    /// How its checks stand on the hosting services, where any ran.
    var checks: CheckStatus?
    /// A lost commit, which only a reflog leads to: its text is dimmed,
    /// and the graph's lines, which run past it too, are not.
    var isLost = false
    /// Folds or unfolds the branch a merge brought in.
    var toggleFold: () -> Void = {}

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if sizeClass == .compact {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        summary
                        if let checks {
                            Spacer(minLength: 0)
                            CommitCheckMark(commit: row.id, status: checks, scale: .medium)
                        }
                    }
                    HStack(spacing: 6) {
                        author
                        if columns.hash { hash }
                        Spacer(minLength: 4)
                        if columns.date { date }
                    }
                    .font(.caption)
                }
                .padding(.vertical, 7)
            } else {
                // The columns the header names, as wide as it has them.
                HStack(alignment: .firstTextBaseline, spacing: HistoryColumnWidths.spacing) {
                    if columns.hash {
                        hash.frame(width: widths.hash, alignment: .leading)
                    }
                    // The mark stands at the middle of the message beside it,
                    // tags and all: a tag's text is smaller than the
                    // message's, so its middle is not that of a line of
                    // the row's text set on the same baseline.
                    HStack(spacing: HistoryColumnWidths.spacing) {
                        if columns.checks {
                            checkColumn
                        }
                        summary
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if columns.author {
                        author.frame(width: widths.author, alignment: .leading)
                    }
                    if columns.date {
                        date.frame(width: widths.date, alignment: .leading)
                    }
                }
                .font(size == .compact ? .callout : nil)
                .padding(.vertical, size == .compact ? 2 : 5)
            }
        }
        .opacity(isLost ? 0.5 : 1)
        .padding(.leading, showsGraph ? GraphCell.width(forLanes: graphWidth) + 6 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .leading) {
            if showsGraph {
                GraphCell(row: row.graph, width: graphWidth, fold: row.fold, toggleFold: toggleFold)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isHead ? "HEAD" : isLost ? "Lost commit" : "")
    }

    private var summary: some View {
        HStack(spacing: 4) {
            ForEach(labels) { label in
                RefBadge(label: label)
                    .fixedSize()
            }
            Text(row.commit.summary)
                .fontWeight(isHead ? .bold : nil)
                .lineLimit(1)
            if hasNote {
                NoteMark()
            }
        }
    }

    /// The mark of the commit's checks in its column, empty for a commit
    /// nothing ran for. The column has no height of its own and the mark
    /// is laid over it, so a mark larger than the text leaves the row as
    /// tall as it was.
    private var checkColumn: some View {
        Color.clear
            .frame(width: HistoryColumnWidths.checks, height: 0)
            .overlay {
                if let checks {
                    CommitCheckMark(commit: row.id, status: checks, scale: size == .compact ? .medium : .large)
                }
            }
    }

    private var author: some View {
        Text(row.commit.author.name)
            .lineLimit(1)
    }

    private var hash: some View {
        Text(row.commit.id.abbreviated())
            .font(.smallCode)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var date: some View {
        // The row's own text, with figures of one width so dates line up.
        Text(row.commit.author.date, format: .dateTime.day().month(.defaultDigits).year(.twoDigits))
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// Asks for a new branch's name.
struct NewBranchSheet: View {
    var model: RepositoryModel
    /// The commit to branch from; `HEAD` when `nil`.
    var startingPoint: OID?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var checksOut = true

    var body: some View {
        SheetStack("New Branch") {
            Form {
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
                    .branchNameInput($name)
                LabeledContent("Starting Point") {
                    Text(startingPoint?.abbreviated() ?? "HEAD")
                        .font(.code)
                }
                Toggle("Check Out", isOn: $checksOut)
            }
            .sheetFormStyle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .sheetMinimumSize(width: 360)
    }

    private func create() {
        let name = name.trimmingCharacters(in: .whitespaces)
        let checksOut = checksOut
        let startingPoint = startingPoint
        dismiss()
        Task {
            await model.perform(checksOut ? .checkout : .createBranch) { repository in
                let branch = try await repository.createBranch(named: name, at: startingPoint)
                if checksOut {
                    try await repository.checkOut(branch: branch)
                }
            }
        }
    }
}

private extension View {
    /// Runs an action on a double tap, where a list has no double-click of
    /// its own. Alongside the list's tap, so the first tap still selects
    /// the row without waiting to see whether a second follows.
    @ViewBuilder
    func checksOutOnDoubleTap(_ action: @escaping () -> Void) -> some View {
        #if os(iOS)
        contentShape(Rectangle())
            .simultaneousGesture(TapGesture(count: 2).onEnded(action))
        #else
        self
        #endif
    }
}
