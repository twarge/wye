import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// How the list of repositories is laid out: a list grouped as the user
/// sorted it, or a board with a column for each stage work is at.
enum RepositoryLibraryLayout: String, CaseIterable, Identifiable {
    case list
    case board

    var id: Self { self }

    /// The board where there is room for its columns; iOS opens on the
    /// list, which its offers and swipes are made for.
    static var standard: Self {
        #if os(macOS)
        .board
        #else
        .list
        #endif
    }

    var title: String {
        switch self {
        case .list: "List"
        case .board: "Board"
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .board: "rectangle.split.3x1"
        }
    }
}

/// A column of the board: how far a repository's work has got, from this
/// device to its remote and back.
enum BoardColumn: String, CaseIterable, Identifiable, Sendable {
    /// Changes not yet committed.
    case changes
    /// Commits not yet pushed, or a branch not yet published.
    case toPush
    /// Commits to pull, on its branch or another.
    case toPull
    /// Nothing to commit, push or pull here, but checks that failed or
    /// pull requests that wait for review.
    case checksAndReviews
    case upToDate
    /// Not read yet, or its folder is gone. Shown only when it holds one.
    case unknown

    var id: Self { self }

    /// The repositories as each column lists them: the most recently pushed
    /// first, then those never pushed, or not read yet, by name.
    static func sortedByLastPush(
        _ bookmarks: [RepositoryBookmark], lastPushed: (RepositoryBookmark) -> Date?
    ) -> [RepositoryBookmark] {
        bookmarks.map { ($0, lastPushed($0) ?? .distantPast) }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.0.name.localizedStandardCompare(rhs.0.name) == .orderedAscending
            }
            .map(\.0)
    }

    /// The column a repository stands in: the first of its reasons to be
    /// looked at, in the order its work goes. Changes come before the
    /// commits they will make, those before what there is to pull, and
    /// that before what waits on the hosting service.
    static func of(_ review: RepositoryReview?, isMissing: Bool) -> BoardColumn {
        guard let review, !isMissing else { return .unknown }
        if !review.entries.isEmpty { return .changes }
        if review.ahead > 0 || review.isUnpublished { return .toPush }
        if review.behind > 0 || !review.otherBranches.isEmpty { return .toPull }
        if !review.failedChecks.isEmpty || !review.reviewRequests.isEmpty { return .checksAndReviews }
        return .upToDate
    }

    var title: String {
        switch self {
        case .changes: "Changes"
        case .toPush: "To Push"
        case .toPull: "To Pull"
        case .checksAndReviews: "Checks and Reviews"
        case .upToDate: "Up to Date"
        case .unknown: "Unknown"
        }
    }

    var symbol: String {
        switch self {
        case .changes: "pencil"
        case .toPush: "arrow.up"
        case .toPull: "arrow.down"
        case .checksAndReviews: "exclamationmark.bubble"
        case .upToDate: "checkmark"
        case .unknown: "questionmark.folder"
        }
    }

    var tint: Color {
        switch self {
        case .changes: .orange
        case .toPush: .blue
        case .toPull: .purple
        case .checksAndReviews: .red
        case .upToDate: .green
        case .unknown: .secondary
        }
    }

    /// What an empty column says.
    var emptyText: String {
        switch self {
        case .changes: "Nothing to commit"
        case .toPush: "Nothing to push"
        case .toPull: "Nothing to pull"
        case .checksAndReviews: "No failed checks or reviews"
        case .upToDate: "None"
        case .unknown: "None"
        }
    }
}

/// The repositories as a board: a column for each stage their work is at,
/// each repository a card in the first that applies, the most recently
/// pushed first. A card says how much is waiting, not which files or
/// commits: the repository's own window is for those, and a card opens it.
/// Only what a search names is shown.
struct RepositoryBoard: View {
    var query: String
    var open: (RepositoryBookmark) -> Void
    /// Asks for a group's name, for a card's Move to Group menu.
    var nameGroup: (GroupNaming) -> Void

    @Environment(RepositoryLibrary.self) private var library
    @Environment(WindowActions.self) private var actions
    @State private var model: ReviewModel
    /// How wide the board is, which its columns share out.
    @State private var width: CGFloat = 0
    private var captions: ReviewCaptions { .shared }

    private static let spacing: CGFloat = 12
    private static let margin: CGFloat = 16

    /// - Parameter model: What reads the repositories and asks their
    ///   services: the app's one, which the list shows too.
    init(
        query: String, open: @escaping (RepositoryBookmark) -> Void,
        nameGroup: @escaping (GroupNaming) -> Void, model: ReviewModel = .shared
    ) {
        self.query = query
        self.open = open
        self.nameGroup = nameGroup
        _model = State(initialValue: model)
    }

    var body: some View {
        let columns = self.columns
        let columnWidth = self.columnWidth(count: columns.count)
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(columns, id: \.column) { entry in
                    BoardColumnView(column: entry.column, count: entry.bookmarks.count) {
                        ForEach(entry.bookmarks) { bookmark in
                            card(bookmark)
                        }
                    }
                    .frame(width: columnWidth)
                }
            }
            .padding(Self.margin)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .dropDestination(for: URL.self) { urls, _ in actions.drop(urls, into: nil, in: library) }
        .overlay {
            if !query.isEmpty, columns.allSatisfy(\.bookmarks.isEmpty) {
                ContentUnavailableView.search(text: query)
            }
        }
        .readsRepositories(model)
    }

    /// Every column, with the repositories the search names in it, the most
    /// recently pushed first; the unknown one only when it holds one.
    private var columns: [(column: BoardColumn, bookmarks: [RepositoryBookmark])] {
        let matching = library.listedBookmarks.filter { model.matches($0, query: query, in: library) }
        let sorted = BoardColumn.sortedByLastPush(matching) { model.reviews[$0.id]?.lastPushed }
        let byColumn = Dictionary(grouping: sorted) { bookmark in
            BoardColumn.of(model.reviews[bookmark.id], isMissing: model.missing.contains(bookmark.id))
        }
        return BoardColumn.allCases.compactMap { column in
            let bookmarks = byColumn[column] ?? []
            return column == .unknown && bookmarks.isEmpty ? nil : (column, bookmarks)
        }
    }

    /// The columns share the board's width, none narrower than a card
    /// reads well at; on a narrow screen each is nearly as wide as it, with
    /// the next one showing at the edge.
    private func columnWidth(count: Int) -> CGFloat {
        guard width > 0, count > 0 else { return 260 }
        if width < 600 { return max(width - 3 * Self.margin - Self.spacing, 200) }
        let shared = (width - 2 * Self.margin - Self.spacing * CGFloat(count - 1)) / CGFloat(count)
        return max(shared, 220)
    }

    private func card(_ bookmark: RepositoryBookmark) -> some View {
        let review = model.reviews[bookmark.id]
        let isMissing = model.missing.contains(bookmark.id)
        return RepositoryCard(
            name: bookmark.name, path: library.path(of: bookmark), group: library.group(of: bookmark)?.name,
            review: review, isMissing: isMissing, caption: captions.caption(for: bookmark.id),
            isPushing: model.pushing.contains(bookmark.id),
            open: { open(bookmark) }, push: { actions.push(bookmark, in: library) }
        )
        // Only for cards the board shows, and again when the changes change.
        .task(id: review) {
            if let review { await captions.describe(review, in: library) }
        }
        .contextMenu {
            RepositoryContextMenu(bookmark: bookmark, isMissing: isMissing, open: open, nameGroup: nameGroup)
        }
    }
}

/// A column of the board: what it holds, how many, and its cards.
private struct BoardColumnView<Cards: View>: View {
    var column: BoardColumn
    var count: Int
    @ViewBuilder var cards: Cards

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: column.symbol)
                    .foregroundStyle(column.tint)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(column.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(count, format: .number)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("^[\(count) repository](inflect: true)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView(.vertical) {
                LazyVStack(spacing: 8) {
                    if count == 0 {
                        Text(column.emptyText)
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    }
                    cards
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
    }
}

/// A repository on the board: its name and where `HEAD` is, how much is
/// waiting, what the on-device model says its work is about, and its
/// folder. The card opens the repository; the button at its foot pushes.
private struct RepositoryCard: View {
    var name: String
    var path: String?
    var group: String?
    /// What was read of it; `nil` until it is read, and when it cannot be.
    var review: RepositoryReview?
    /// Whether its folder is gone.
    var isMissing: Bool
    var caption: String?
    var isPushing: Bool
    var open: () -> Void
    var push: () -> Void

    /// How large the mark of the checks is: half again as large as the
    /// card's other marks, as the text they share grows and shrinks.
    @ScaledMetric(relativeTo: .callout) private var checksMarkSize = Self.calloutSize * 1.5

    /// The callout style's size at the standard text size.
    private static var calloutSize: CGFloat {
        #if os(macOS)
        NSFont.preferredFont(forTextStyle: .callout).pointSize
        #else
        UIFont.preferredFont(
            forTextStyle: .callout, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
        ).pointSize
        #endif
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(name)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let review, !isGone { marks(review) }
                }
                if !isGone { head }
                Text(standing)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let caption, !isGone {
                    Label(caption, systemImage: "sparkles")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .help("Written on this device by Apple Intelligence")
                        .transition(.opacity)
                }
                HStack(alignment: .center, spacing: 8) {
                    Text(footer)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    // Room for the button laid over the card: one button
                    // cannot hold another.
                    if let review, !isGone {
                        RepositoryPushButton(review: review, isPushing: isPushing, push: push).hidden()
                    }
                }
                .padding(.top, 2)
            }
            .animation(.default, value: caption)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: .rect(cornerRadius: 10))
            .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .pointerHover()
        .overlay(alignment: .bottomTrailing) {
            if let review, !isGone {
                RepositoryPushButton(review: review, isPushing: isPushing, push: push)
                    .padding(10)
            }
        }
    }

    private var isGone: Bool {
        path == nil || isMissing
    }

    /// How much is waiting, counted: never the files or commits themselves.
    private var standing: String {
        if isGone { return "Folder not found" }
        return review?.summary ?? "Not read yet"
    }

    /// Its group, if any, and where its folder is.
    private var footer: String {
        let place = path ?? ""
        guard let group else { return place }
        return place.isEmpty ? group : "\(group) · \(place)"
    }

    /// Where `HEAD` is: the checked-out branch, or the commit it is detached at.
    @ViewBuilder
    private var head: some View {
        if let name = review?.branch ?? review?.detachedAt {
            let isDetached = review?.branch == nil
            Label(name, systemImage: isDetached ? "smallcircle.filled.circle" : "arrow.triangle.branch")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(isDetached ? "Detached HEAD" : "Current branch")
        }
    }

    /// What stands out at the card's top: how many pull requests wait for
    /// review, how many commits there are to pull, and how the checks of
    /// its active branches stand, the worst of them, said in full for each
    /// branch by its help.
    @ViewBuilder
    private func marks(_ review: RepositoryReview) -> some View {
        HStack(spacing: 8) {
            if !review.reviewRequests.isEmpty {
                let count = review.reviewRequests.count
                let shown = review.hasMoreReviewRequests ? "\(count)+" : "\(count)"
                Label(shown, systemImage: "arrow.triangle.pull")
                    .foregroundStyle(.green)
                    .accessibilityLabel("^[\(count) pull request](inflect: true) to review")
                    .help("Pull requests that ask for your review")
            }
            if review.behind > 0 {
                Label("\(review.behind)", systemImage: "arrow.down")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("^[\(review.behind) commit](inflect: true) to pull")
                    .help("Commits to pull, as of the last fetch")
            }
            // Last, so it stands in the card's corner.
            if let status = review.checksStatus {
                let sentence = review.checksSentence ?? status.summary
                Image(systemName: status.symbol)
                    .font(.system(size: checksMarkSize))
                    .foregroundStyle(status.color)
                    .accessibilityLabel(sentence)
                    .help(sentence)
            }
        }
        .font(.callout.monospacedDigit())
        .labelStyle(.titleAndIcon)
    }
}
