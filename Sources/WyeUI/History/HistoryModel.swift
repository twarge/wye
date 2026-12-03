import Foundation
import GitKit
import Observation

/// A history being shown: its commits, read a page at a time, and their graph.
@MainActor
@Observable
final class HistoryModel {
    struct Row: Identifiable {
        let commit: Commit
        let graph: CommitGraph.Row
        /// For a merge whose branch can fold away: whether it is folded.
        var fold: GraphCell.Fold?

        var id: OID { commit.id }
    }

    /// A line of the list: a commit, or the heading above a day's, week's or
    /// month's commits.
    enum Item: Identifiable {
        /// The heading carries the graph lines that run past it.
        case heading(Date, HistoryPreferences.Grouping, before: OID, lines: [CommitGraph.Line])
        case commit(Row)

        enum ID: Hashable {
            case heading(OID)
            case commit(OID)

            private static let headingPrefix = "heading:"

            /// The row as a remembered scroll position keeps it: a commit
            /// by its hash, a heading by that of the commit after it.
            var name: String {
                switch self {
                case .heading(let before): Self.headingPrefix + before.hex
                case .commit(let id): id.hex
                }
            }

            init?(name: String) {
                if name.hasPrefix(Self.headingPrefix) {
                    guard let before = OID(hex: String(name.dropFirst(Self.headingPrefix.count))) else { return nil }
                    self = .heading(before)
                } else {
                    guard let id = OID(hex: name) else { return nil }
                    self = .commit(id)
                }
            }
        }

        var id: ID {
            switch self {
            case .heading(_, _, let before, _): .heading(before)
            case .commit(let row): .commit(row.id)
            }
        }
    }

    /// The commit the detail column shows. Setting it to one outside the
    /// multiple selection ends that selection.
    var selection: OID? {
        didSet {
            if let selection, !multipleSelection.contains(selection) {
                multipleSelection = []
            }
        }
    }

    /// The commits selected together, when there are two or more. The one
    /// `selection` names stays in detail while it is among them.
    private(set) var multipleSelection: Set<OID> = []

    /// Whether commits are being chosen to act on together, where that
    /// takes a mode of its own: iOS's Edit. The bar under the list then
    /// holds what can be done with them. Leaving the mode ends a selection
    /// of several; the list there drops what is left of it too, as it
    /// does on the way in.
    var isSelectingSeveral = false {
        didSet {
            if !isSelectingSeveral { multipleSelection = [] }
        }
    }

    /// The list's selection: one commit, or several.
    var listSelection: Set<OID> {
        get {
            if multipleSelection.count > 1 { return multipleSelection }
            return selection.map { [$0] } ?? []
        }
        set {
            guard newValue.count > 1 else {
                multipleSelection = []
                selection = newValue.first
                return
            }
            if selection.map({ !newValue.contains($0) }) ?? true {
                selection = newValue.subtracting(multipleSelection).first ?? newValue.first
            }
            multipleSelection = newValue
        }
    }

    /// Sheets and files the commit menus ask for.
    let requests = CommitActionRequests()
    /// The commit the list scrolls to next.
    private(set) var scrollTarget: OID?
    /// Whether that scroll gives way to a list that has just reopened
    /// where it was left: the commit a window opens with is selected
    /// wherever it is, on screen or not, as it was when the window closed.
    @ObservationIgnored private(set) var scrollYieldsToRememberedPlace = false

    private(set) var items: [Item] = []
    private(set) var scope: HistoryScope = .allReferences
    private(set) var layout = HistoryPreferences.shared.layout
    /// How the engine reads this history: the layout's options with the
    /// branch filters applied.
    private(set) var options = HistoryPreferences.shared.layout.options
    /// How many commits the whole history holds, once counted.
    private(set) var commitCount: Int?
    /// Whether every commit has been read.
    private(set) var isComplete = false
    /// The lost commits among those listed, which rows show dimmed: the
    /// ones only a reflog leads to, when the layout asks for them.
    private(set) var lostCommits: Set<OID> = []
    /// The widest the graph gets among the rows read so far, in lanes.
    private(set) var graphWidth = 1
    /// A search of this history, which the list shows instead while active.
    let search: SearchModel
    /// The reflog the sidebar's Reflog item lists.
    let reflog: ReflogModel
    /// Commit notes: which commits have one, and the note being edited.
    let notes: CommitNotes

    private let repository: Repository
    private let pageSize = 300
    /// How many commits a history opens with: a tall window's worth, and no
    /// more, since a list on the Mac measures every row it is given, not
    /// only those on screen, and the rest are read as the list reaches them.
    static let firstPageSize = 60
    private var cursor: HistoryCursor?
    private var graph = CommitGraph()
    /// Where the line the graph keeps straight in its first lane starts.
    private var mainLine: OID?
    private var lastPeriod: DateComponents?
    /// Every commit read so far, hidden or not, to lay out again when a
    /// merge folds or unfolds.
    private var commitsRead: [Commit] = []
    /// The merges folded shut, each with the commits it brought in, which
    /// the list leaves out.
    private var folded: [OID: Set<OID>] = [:]
    private var hidden: Set<OID> = []
    private var isLoadingMore = false
    /// Counts reloads, so a page read for an earlier one is dropped, and a
    /// search knows to run again.
    private(set) var generation = 0

    init(repository: Repository) {
        self.repository = repository
        search = SearchModel(repository: repository)
        reflog = ReflogModel(repository: repository)
        notes = CommitNotes(repository: repository)
    }

    /// Switches to another history.
    func show(_ scope: HistoryScope) async {
        guard scope != self.scope else { return }
        self.scope = scope
        selection = nil
        multipleSelection = []
        items = []
        await reload()
    }

    /// Lays the history out again for changed view options or branch filters.
    func apply(_ layout: HistoryLayout, filters: HistoryFilters = HistoryFilters()) async {
        let options = filters.applied(to: layout.options)
        guard layout != self.layout || options != self.options else { return }
        self.layout = layout
        self.options = options
        await reload()
    }

    /// What a reload reads from the repository: handed out by
    /// `beginReload()`, read off the main thread, and shown by
    /// `finishReload(_:with:)`. An opening window reads it along with its
    /// references, in the same turn.
    struct ReloadRequest: Sendable {
        let scope: HistoryScope
        let options: HistoryOptions
        let limit: Int
        /// Whether the commits only a reflog leads to are listed too.
        var showingLostCommits = false
        /// Where the history shown until now was being read, to close.
        let previous: HistoryCursor?
        fileprivate let generation: Int

        /// Reads the top of the history, in the turn of the repository the
        /// caller is in.
        func read(from repository: isolated Repository) -> Top {
            Top(
                start: try? repository.startHistory(
                    scope, options: options, limit: limit, closing: previous, showingStashes: true,
                    showingLostCommits: showingLostCommits
                ),
                noted: (try? repository.notedCommits()) ?? []
            )
        }
    }

    /// What a reload read: all the list needs to show its top at once.
    struct Top: Sendable {
        /// `nil` for a branch with no commits, or a reference that has gone.
        var start: HistoryStart?
        /// The commits that have notes.
        var noted: Set<OID>
    }

    /// Reads the history again from the top.
    func reload() async {
        let request = beginReload()
        // The list keeps showing what it has until the first page arrives.
        let top = await repository.read { request.read(from: $0) }
        guard finishReload(request, with: top) else { return }
        await countCommits(for: request)
    }

    /// Starts a reload: whatever is still being read for the history shown
    /// until now is dropped when it arrives.
    func beginReload() -> ReloadRequest {
        generation += 1
        defer { cursor = nil }
        // As many as a page the list had, so it does not shorten under the
        // user; a history just opened has none.
        let limit = max(Self.firstPageSize, min(commitsRead.count, pageSize))
        return ReloadRequest(
            scope: scope, options: options, limit: limit, showingLostCommits: layout.showsLostCommits,
            previous: cursor, generation: generation
        )
    }

    /// Shows what a reload read. Returns `false`, showing nothing, when a
    /// later reload has taken its place.
    @discardableResult
    func finishReload(_ request: ReloadRequest, with top: Top) -> Bool {
        guard request.generation == generation else {
            if let cursor = top.start?.cursor {
                Task { [repository] in await repository.closeHistory(cursor) }
            }
            return false
        }
        cursor = top.start?.cursor
        commitsRead = []
        mainLine = top.start?.mainLine
        lostCommits = top.start?.lost ?? []
        resetLayout()
        append(top.start?.commits ?? [], of: request.limit)
        if let selection, !contains(selection) {
            self.selection = nil
        }
        multipleSelection = multipleSelection.filter(contains)
        if multipleSelection.count < 2 { multipleSelection = [] }
        notes.show(top.noted)
        return true
    }

    /// Counts the history's commits, which walks all of it: once its top is
    /// on screen.
    func countCommits(for request: ReloadRequest) async {
        let count = try? await repository.commitCount(in: request.scope, options: request.options)
        if request.generation == generation {
            commitCount = count ?? 0
        }
    }

    /// Reads the next page, when the list has scrolled to its end.
    ///
    /// - Parameter most: The most commits to read, for a reader that knows
    ///   how many it needs; otherwise a page.
    func loadMore(atMost most: Int? = nil) async {
        guard let cursor, !isComplete, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let generation = generation
        let size = most.map { min(max($0, 1), pageSize) } ?? pageSize
        // A page may be all commits of folded merges: read on until rows arrive.
        let count = items.count
        while items.count == count, !isComplete {
            guard let page = try? await repository.nextCommits(from: cursor, limit: size),
                  generation == self.generation else { return }
            append(page, of: size)
        }
    }

    /// Folds a merge shut, hiding the commits it brought in, or opens it.
    func toggleFold(of merge: OID) async {
        if folded[merge] != nil {
            folded[merge] = nil
        } else {
            guard let merged = try? await repository.commitsMerged(by: merge), !merged.isEmpty else { return }
            folded[merge] = Set(merged)
        }
        layOutAgain()
        // A selected commit that folded away gives its place to the merge.
        if let selection, hidden.contains(selection) {
            self.selection = merge
        }
        multipleSelection.subtract(hidden)
        if multipleSelection.count < 2 { multipleSelection = [] }
    }

    private func layOutAgain() {
        hidden = folded.values.reduce(into: []) { $0.formUnion($1) }
        resetLayout()
        layOut(commitsRead)
    }

    private func resetLayout() {
        items = []
        // None where a folded merge hides where it starts.
        graph = CommitGraph(mainLine: mainLine.flatMap { hidden.contains($0) ? nil : $0 })
        lastPeriod = nil
        graphWidth = 1
    }

    /// Selects a commit and scrolls to it, reading on until it is reached.
    /// Returns `false` when the history does not hold it.
    @discardableResult
    func reveal(_ id: OID, readingAtMost limit: Int = 50_000, yieldingToRememberedScroll yields: Bool = false) async -> Bool {
        await search.cancelAndClear()
        // Without the branch filters, which may have hidden it.
        await apply(layout)
        // Out of any folded merge too.
        let holding = folded.filter { $0.value.contains(id) }.keys
        if !holding.isEmpty {
            for merge in holding { folded[merge] = nil }
            layOutAgain()
        }
        // Until another reveal takes its place.
        while !contains(id), !isComplete, rowCount < limit, !Task.isCancelled {
            let count = items.count
            await loadMore()
            if items.count == count { break }
        }
        guard contains(id), !Task.isCancelled else { return false }
        selection = id
        scrollYieldsToRememberedPlace = yields
        scrollTarget = id
        return true
    }

    /// Selects a commit and scrolls to it: where the list shows it already,
    /// leaving the search and branch filters as they are; otherwise as
    /// `reveal(_:)` does.
    ///
    /// - Parameter yields: Whether the scroll gives way to a list that has
    ///   reopened where it was left, as for the commit a window opens with.
    @discardableResult
    func select(_ id: OID, yieldingToRememberedScroll yields: Bool = false) async -> Bool {
        if !search.isActive, contains(id) {
            selection = id
            scrollYieldsToRememberedPlace = yields
            scrollTarget = id
            return true
        }
        return await reveal(id, yieldingToRememberedScroll: yields)
    }

    func didScroll() {
        scrollTarget = nil
        scrollYieldsToRememberedPlace = false
    }

    /// The furthest row a list is taken back to when it opens. A list
    /// scrolled to a row lays out every row it holds, on the Mac the
    /// better part of a millisecond each: one left further down than this
    /// opens at its top instead of keeping the window waiting.
    static let deepestRowReopened = 200
    /// How many rows may have arrived above that row since, at most, for
    /// the list still to go back to it.
    static let mostRowsArrivedAbove = 200

    /// Reads on until the list holds the row a remembered scroll position
    /// goes back to, and a window's worth below it, and no more than that.
    /// Returns `false` when the list is not to go back there: the row has
    /// no name, is further down than a list is taken back to, or is no
    /// longer in this history.
    func readOn(for mark: ScrollMark) async -> Bool {
        guard let anchor = mark.anchor.flatMap({ Item.ID(name: $0.name) }), let rows = mark.rows,
              rows <= Self.deepestRowReopened else { return false }
        while !Task.isCancelled {
            let wanted: Int
            if let index = items.firstIndex(where: { $0.id == anchor }) {
                wanted = index + 1 + Self.firstPageSize
                if items.count >= wanted || isComplete { return true }
            } else if items.count < rows + Self.firstPageSize {
                // Where it was, and a window's worth below it.
                wanted = rows + Self.firstPageSize
                if isComplete { return false }
            } else {
                // Further down, then, by what has arrived above it since.
                wanted = rows + Self.mostRowsArrivedAbove
                if items.count >= wanted || isComplete { return false }
            }
            let count = items.count
            await loadMore(atMost: wanted - count)
            if items.count == count { break }
        }
        return false
    }

    /// The commits among `ids`, in the order the list shows them: newest
    /// first, as the history lists them.
    func commits(_ ids: Set<OID>) -> [Commit] {
        if search.isActive {
            return search.results.filter { ids.contains($0.id) }
        }
        return items.compactMap { item in
            if case .commit(let row) = item, ids.contains(row.id) { return row.commit }
            return nil
        }
    }

    private var rowCount: Int { items.count }

    /// The commits read so far, for the author filter's menu.
    var loadedCommits: some Sequence<Commit> {
        items.lazy.compactMap { item in
            if case .commit(let row) = item { return row.commit }
            return nil
        }
    }

    func contains(_ id: OID) -> Bool {
        items.contains { $0.id == .commit(id) }
    }

    /// Adds the commits read when `limit` were asked for: fewer end the history.
    private func append(_ commits: [Commit], of limit: Int) {
        isComplete = commits.count < limit
        commitsRead += commits
        layOut(commits)
    }

    private func layOut(_ commits: [Commit]) {
        let calendar = Calendar.current
        let components: Set<Calendar.Component>? = switch layout.grouping {
        case .day: [.year, .month, .day]
        case .week: [.yearForWeekOfYear, .weekOfYear]
        case .month: [.year, .month]
        case .none: nil
        }
        let firstParentOnly = options.firstParentOnly
        for commit in commits where !hidden.contains(commit.id) {
            if let components {
                let period = calendar.dateComponents(components, from: commit.author.date)
                if period != lastPeriod {
                    lastPeriod = period
                    items.append(.heading(commit.author.date, layout.grouping, before: commit.id, lines: graph.openLines))
                }
            }
            // Following first parents only, the other parents are not listed
            // and get no lane.
            // A folded merge draws only the line it sits on, and no line
            // leads to a commit that is folded away.
            let isFolded = folded[commit.id] != nil
            var parents = firstParentOnly || isFolded ? Array(commit.parentIDs.prefix(1)) : commit.parentIDs
            parents.removeAll(where: hidden.contains)
            let row = graph.append(commit.id, parents: parents)
            graphWidth = max(graphWidth, row.width)
            let canFold = commit.parentIDs.count > 1 && !firstParentOnly
            let fold: GraphCell.Fold? = canFold ? (isFolded ? .folded : .open) : nil
            items.append(.commit(Row(commit: commit, graph: row, fold: fold)))
        }
    }
}
