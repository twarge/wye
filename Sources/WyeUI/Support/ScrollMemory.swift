import SwiftUI
#if os(macOS)
import AppKit
private typealias PlatformView = NSView
private typealias PlatformScrollView = NSScrollView
#else
import UIKit
private typealias PlatformView = UIView
private typealias PlatformScrollView = UIScrollView
#endif

/// Where a list was scrolled to, kept so that it opens there again.
struct ScrollMark: Codable, Hashable, Sendable {
    /// How far its content was scrolled from its top, in points.
    var y: Double
    /// The row at the top of what the list showed, for a list that names
    /// its rows: where it goes back to. How far down a row is depends on
    /// the heights of the rows above it, and a list that reads its rows as
    /// it goes only guesses at those it has not shown yet, so the same
    /// distance in a list just made is another row.
    var anchor: Anchor?
    /// How many rows the list has to hold to show that row; `nil` for a
    /// list that holds all its rows from the start.
    var rows: Int?

    /// A row by a name of the list's choosing.
    struct Anchor: Codable, Hashable, Sendable {
        var name: String
        /// How far the list was scrolled past the row's top, in points.
        var offset: Double
    }

    /// Whether the list was at its top, where there is nothing to scroll
    /// back to: it opens there anyway, on whatever is newest.
    var isAtTop: Bool { y <= 1 }

    /// The mark for a list scrolled `y` points down with `anchor` at its
    /// top, in whole points: nothing finer is worth keeping again for.
    static func measured(y: Double, anchor: Anchor? = nil, rows: Int? = nil) -> ScrollMark {
        var mark = ScrollMark(y: max(0, y).rounded())
        guard !mark.isAtTop, let anchor else { return mark }
        mark.anchor = Anchor(name: anchor.name, offset: anchor.offset.rounded())
        mark.rows = rows
        return mark
    }
}

/// How a list names its rows, for one that reads them as it goes: it is
/// scrolled back to the row that was at its top, by name.
struct ScrollAnchors {
    /// The name of the row that comes at `index` among the `count` rows
    /// the platform's list holds, in that row's section, and how many rows
    /// the list has to hold to show it; `nil` for a row that is not one to
    /// go back to.
    var name: @MainActor (_ index: Int, _ count: Int) -> (name: String, rows: Int)?
    /// Where the row of that name comes among `count`; `nil` when the list
    /// does not hold it, or the platform's list has yet to catch up.
    var index: @MainActor (_ name: String, _ count: Int) -> Int?
    /// Scrolls the row of that name to the top of the list. Returns
    /// `false` when the list does not hold it.
    var reveal: @MainActor (_ name: String) -> Bool
}

extension View {
    /// Has a list open scrolled to where it was left, and says where it is
    /// scrolled to as that changes.
    ///
    /// A list does not say where it is scrolled to, and one that holds all
    /// its rows cannot be told where to scroll but to a row; so this finds
    /// the platform's scroll view behind the list, the one that covers the
    /// same part of the window, and asks and sets its position there. A
    /// list with somewhere to go back to is not shown until it is there,
    /// for the moment that takes: it would show its top first and jump.
    ///
    /// - Parameters:
    ///   - mark: Where the list was left, read once as it appears.
    ///   - isReady: Whether the list holds the rows it means to show first;
    ///     nothing is scrolled until then.
    ///   - isRecording: Whether what the list shows now is what the mark is
    ///     of: not while a search has other rows in it.
    ///   - rows: How many rows the list holds, for one that reads them as
    ///     it is scrolled: where it is scrolled to is looked at again when
    ///     that changes.
    ///   - anchors: How it names its rows, for one that reads them as it
    ///     is scrolled: it goes back to the row that was at its top, and
    ///     nowhere when that row cannot be named.
    ///   - prepare: Reads on until the list holds what the mark needs.
    ///     Returns `false` when the list is not to go back there.
    ///   - isSuperseded: Whether something has scrolled the list elsewhere
    ///     meanwhile, which then stands.
    ///   - arrived: Told once the list is where it opens, back where it
    ///     was left or not.
    ///   - save: Told where the list is scrolled to, a moment after it
    ///     stops, and as it goes away.
    func remembersScroll(
        from mark: @escaping @MainActor () -> ScrollMark?, isReady: Bool = true, isRecording: Bool = true,
        rows: Int? = nil, anchors: ScrollAnchors? = nil,
        prepare: (@MainActor (ScrollMark) async -> Bool)? = nil,
        isSuperseded: @escaping @MainActor () -> Bool = { false },
        arrived: @escaping @MainActor () -> Void = {},
        save: @escaping @MainActor (ScrollMark) -> Void
    ) -> some View {
        modifier(RememberedScroll(
            mark: mark, isReady: isReady, isRecording: isRecording, rows: rows, anchors: anchors,
            prepare: prepare, isSuperseded: isSuperseded, arrived: arrived, save: save
        ))
    }
}

private struct RememberedScroll: ViewModifier {
    var mark: @MainActor () -> ScrollMark?
    var isReady: Bool
    var isRecording: Bool
    var rows: Int?
    var anchors: ScrollAnchors?
    var prepare: (@MainActor (ScrollMark) async -> Bool)?
    var isSuperseded: @MainActor () -> Bool
    var arrived: @MainActor () -> Void
    var save: @MainActor (ScrollMark) -> Void

    @State private var tracker = ScrollTracker()
    /// Whether the list is kept out of sight until it is where it was left.
    @State private var isHeld = false

    /// The longest a list is kept out of sight, whatever it waits for.
    private static let longestHold = Duration.milliseconds(700)
    /// The longest a list is given to hold the rows to go back to.
    private static let longestWait = Duration.milliseconds(1500)
    /// How long the list is given to lay itself out between looks.
    private static let pause = Duration.milliseconds(20)

    func body(content: Content) -> some View {
        content
            .opacity(isHeld ? 0 : 1)
            // As large as the list, which is how its scroll view is told
            // from the others in the window.
            .background { ScrollViewProbe(tracker: tracker) }
            .onAppear { hold() }
            .onScrollGeometryChange(for: ScrollTracker.Measure.self) { geometry in
                ScrollTracker.Measure(
                    y: geometry.contentOffset.y + geometry.contentInsets.top, container: geometry.containerSize.height
                )
            } action: { _, measure in
                tracker.measure = measure
                record()
            }
            .onChange(of: Listed(rows: rows, isRecording: isRecording), initial: true) { _, listed in
                tracker.listed = listed
                // Other rows at the same place are another place to come back to.
                record()
            }
            .task(id: isReady) { await restore() }
            .onDisappear { tracker.flush(save) }
    }

    /// Keeps a list just made out of sight if it has somewhere to go back
    /// to, until it is there or a moment has passed.
    private func hold() {
        guard tracker.phase == .waiting, !isHeld, let mark = tracker.takeMark(mark), !mark.isAtTop,
              !isSuperseded() else { return }
        isHeld = true
        tracker.release = Task {
            try? await Task.sleep(for: Self.longestHold)
            if !Task.isCancelled { isHeld = false }
        }
    }

    private func show() {
        tracker.release?.cancel()
        tracker.release = nil
        if isHeld { isHeld = false }
    }

    /// Scrolls to where the list was left, once it holds the rows for it,
    /// and only then starts to note where it is: until it has, the list is
    /// at its top only because it has just been made.
    private func restore() async {
        guard isReady, tracker.phase != .recording else { return }
        tracker.phase = .restoring
        defer {
            if !Task.isCancelled {
                tracker.phase = .recording
                show()
                arrived()
            }
        }
        guard let mark = tracker.takeMark(mark), !mark.isAtTop, !isSuperseded() else { return }
        if let prepare, await !prepare(mark) { return }
        // The rows are laid out a moment after they are given: wait for
        // them, but not for long.
        let deadline = ContinuousClock.now + Self.longestWait
        while !Task.isCancelled, !isSuperseded() {
            let isLate = ContinuousClock.now > deadline
            if tracker.find(retrying: true) != nil {
                if let anchors {
                    guard let anchor = mark.anchor else { return }
                    if anchors.reveal(anchor.name) {
                        await settle(on: anchor, anchors: anchors)
                        return
                    }
                } else if let measure = tracker.measure, measure.container > 0, tracker.canReach(mark.y) || isLate {
                    // As far as there is, where the list has grown shorter.
                    tracker.scroll(to: mark.y)
                    await settle(at: mark.y)
                    return
                }
            }
            if isLate { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    /// Has the row that was at the top exactly where it was, once the list
    /// has scrolled to it: as far past its top as the list was. Again
    /// where the list moves since: one given more rows lays itself out a
    /// moment later, from its top.
    private func settle(on anchor: ScrollMark.Anchor, anchors: ScrollAnchors) async {
        var looksRight = 0
        for _ in 0..<10 {
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled, !isSuperseded() else { return }
            // Until the platform's list has the rows the list was given.
            guard let top = tracker.topRow(), let position = tracker.position,
                  let index = anchors.index(anchor.name, top.count) else { continue }
            guard let start = tracker.place(ofRow: index, in: top.section) else {
                // Not on screen, or near it: the list scrolls to it again.
                looksRight = 0
                if !anchors.reveal(anchor.name) { return }
                continue
            }
            let place = start + anchor.offset
            if abs(place - position) <= 1 || !tracker.canReach(place) {
                // And stays there for a look more.
                looksRight += 1
                if looksRight == 2 { return }
            } else {
                looksRight = 0
                tracker.scroll(to: place)
            }
        }
    }

    /// Scrolls there again where the list has moved since.
    private func settle(at target: Double) async {
        var looksRight = 0
        for _ in 0..<8 {
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled, !isSuperseded(), let position = tracker.position else { return }
            if abs(position - target) <= 1 || !tracker.canReach(target) {
                looksRight += 1
                if looksRight == 2 { return }
                continue
            }
            looksRight = 0
            tracker.scroll(to: target)
        }
    }

    private func record() {
        guard let mark = placeNow() else { return }
        // Looked at again once the list has stopped: the rows that come on
        // screen as it is scrolled are laid out a moment after it says so,
        // and until then the one at the top may not be there to name.
        tracker.note(mark, again: placeNow, save: save)
    }

    /// Where the list is scrolled to now; `nil` while that is not a place
    /// to come back to.
    private func placeNow() -> ScrollMark? {
        guard tracker.phase == .recording, tracker.listed.isRecording,
              let measure = tracker.measure, measure.container > 0 else { return nil }
        guard let anchors, measure.y > 1, let top = tracker.topRow(),
              let named = anchors.name(top.index, top.count) else { return .measured(y: measure.y) }
        return .measured(y: measure.y, anchor: ScrollMark.Anchor(name: named.name, offset: top.offset), rows: named.rows)
    }
}

/// What the list says of itself, kept where a task begun earlier reads the
/// newest.
private struct Listed: Hashable {
    var rows: Int?
    var isRecording = true
}

/// One list's scroll view, once found, and where it is scrolled to.
@MainActor
private final class ScrollTracker {
    struct Measure: Hashable {
        /// How far the content is scrolled from its top.
        var y: Double
        var container: Double
    }

    /// A row of the platform's list that is on screen.
    struct Row {
        /// The section, where the platform's list has them; otherwise 0.
        var section: Int
        var index: Int
        /// How many rows the section holds.
        var count: Int
        /// How far the list is scrolled past the row's top.
        var offset: Double
    }

    enum Phase {
        /// The list has just been made and has yet to be scrolled back.
        case waiting, restoring
        /// Where it is scrolled to is where the user has it.
        case recording
    }

    var phase = Phase.waiting
    var measure: Measure?
    var listed = Listed()
    weak var probe: PlatformView?
    /// Shows a list kept out of sight, if nothing has by then.
    var release: Task<Void, Never>?
    private weak var scrollView: PlatformScrollView?
    /// When the scroll view was last looked for and not found.
    private var missedAt: ContinuousClock.Instant?
    private var initial: ScrollMark??
    private var noted: ScrollMark?
    private var saved: ScrollMark?
    private var pendingSave: Task<Void, Never>?

    /// The mark the list was made with: read once, so that what the list
    /// notes of itself later is not taken for where it was left.
    func takeMark(_ read: () -> ScrollMark?) -> ScrollMark? {
        if let initial { return initial }
        let mark = read()
        initial = .some(mark)
        saved = mark
        return mark
    }

    /// Notes where the list is, and says so once it has stayed there a
    /// moment, having looked `again` at where that is.
    func note(
        _ mark: ScrollMark, again: @escaping @MainActor () -> ScrollMark?, save: @escaping @MainActor (ScrollMark) -> Void
    ) {
        guard mark != noted else { return }
        noted = mark
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            if let settled = again() { self.noted = settled }
            self.flush(save)
        }
    }

    func flush(_ save: @MainActor (ScrollMark) -> Void) {
        pendingSave?.cancel()
        pendingSave = nil
        guard let noted, noted != saved else { return }
        saved = noted
        save(noted)
    }

    /// The scroll view that covers what the probe covers: the list's.
    ///
    /// - Parameter retrying: Whether to look through the window again
    ///   though it was not there a moment ago: not for every point a list
    ///   is scrolled.
    func find(retrying: Bool = false) -> PlatformScrollView? {
        if let scrollView, scrollView.window != nil { return scrollView }
        if !retrying, let missedAt, ContinuousClock.now - missedAt < .milliseconds(500) { return nil }
        missedAt = .now
        guard let probe, let window = probe.window else { return nil }
        let frame = probe.convert(probe.bounds, to: nil)
        guard frame.width > 0, frame.height > 0 else { return nil }
        #if os(macOS)
        guard let root = window.contentView else { return nil }
        #else
        let root: UIView = window
        #endif
        var best: PlatformScrollView?
        // At least half the same, so that a list not yet in the window is
        // not mistaken for another.
        var bestScore = 0.5
        var remaining = [root]
        while let view = remaining.popLast() {
            if let candidate = view as? PlatformScrollView, !candidate.isHidden {
                let other = candidate.convert(candidate.bounds, to: nil)
                let overlap = frame.intersection(other)
                let union = frame.union(other)
                if !overlap.isNull, union.width > 0, union.height > 0 {
                    let score = (overlap.width * overlap.height) / (union.width * union.height)
                    if score > bestScore {
                        best = candidate
                        bestScore = score
                    }
                }
            }
            remaining.append(contentsOf: view.subviews)
        }
        scrollView = best
        if best != nil { missedAt = nil }
        return best
    }

    /// How far the list's content is scrolled from its top now.
    var position: Double? {
        guard let scrollView = find() else { return nil }
        #if os(macOS)
        return Double(scrollView.contentView.bounds.minY + scrollView.contentInsets.top)
        #else
        return Double(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
        #endif
    }

    /// Scrolls the list's content `y` points from its top, or as far as it goes.
    func scroll(to y: Double) {
        guard let scrollView = find() else { return }
        #if os(macOS)
        let clip = scrollView.contentView
        var bounds = clip.bounds
        bounds.origin.y = y - scrollView.contentInsets.top
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scrollView.reflectScrolledClipView(clip)
        #else
        let insets = scrollView.adjustedContentInset
        let offset = CGPoint(x: scrollView.contentOffset.x, y: min(y - insets.top, furthest(scrollView)))
        scrollView.setContentOffset(offset, animated: false)
        #endif
    }

    /// Whether the list has enough below `y` to be scrolled that far.
    func canReach(_ y: Double) -> Bool {
        guard let scrollView = find() else { return false }
        #if os(macOS)
        let clip = scrollView.contentView
        var bounds = clip.bounds
        bounds.origin.y = y - scrollView.contentInsets.top
        return abs(clip.constrainBoundsRect(bounds).minY - bounds.minY) < 1
        #else
        return y - scrollView.adjustedContentInset.top <= furthest(scrollView) + 1
        #endif
    }

    // Only rows on screen are asked about, and only by the views that
    // show them. The platform's list knows nothing sure of the others:
    // on the Mac, asking the table where a row far off is makes it measure
    // every row it holds.

    #if os(macOS)
    /// The row at the top of what the list shows.
    func topRow() -> Row? {
        guard let scrollView = find(), let table = scrollView.documentView as? NSTableView else { return nil }
        let clip = scrollView.contentView
        let top = table.convert(NSPoint(x: clip.bounds.midX, y: clip.bounds.minY + scrollView.contentInsets.top), from: clip).y
        var first: (view: NSTableRowView, minY: CGFloat)?
        // A section's header floats over the rows, and is no row to go by.
        for case let view as NSTableRowView in table.subviews where !view.isFloating && !view.isHidden {
            let frame = view.frame
            guard frame.maxY > top + 0.5 else { continue }
            if let found = first, found.minY <= frame.minY { continue }
            first = (view, frame.minY)
        }
        guard let first else { return nil }
        let index = table.row(for: first.view)
        guard index >= 0 else { return nil }
        return Row(section: 0, index: index, count: table.numberOfRows, offset: Double(top - first.minY))
    }

    /// How far down the list a row on screen starts; `nil` for one that
    /// is not on screen or near it.
    func place(ofRow index: Int, in section: Int) -> Double? {
        guard let scrollView = find(), let table = scrollView.documentView as? NSTableView,
              index >= 0, index < table.numberOfRows,
              let view = table.rowView(atRow: index, makeIfNecessary: false), !view.isFloating else { return nil }
        return Double(table.convert(view.frame.origin, to: scrollView.contentView).y)
    }
    #else
    private func furthest(_ scrollView: UIScrollView) -> CGFloat {
        let insets = scrollView.adjustedContentInset
        return max(-insets.top, scrollView.contentSize.height - scrollView.bounds.height + insets.bottom)
    }

    /// The row at the top of what the list shows.
    func topRow() -> Row? {
        guard let collection = find() as? UICollectionView else { return nil }
        let top = collection.contentOffset.y + collection.adjustedContentInset.top
        var first: (cell: UICollectionViewCell, minY: CGFloat)?
        for cell in collection.visibleCells where !cell.isHidden {
            let frame = cell.frame
            guard frame.maxY > top + 0.5 else { continue }
            if let found = first, found.minY <= frame.minY { continue }
            first = (cell, frame.minY)
        }
        guard let first, let path = collection.indexPath(for: first.cell) else { return nil }
        return Row(
            section: path.section, index: path.item, count: collection.numberOfItems(inSection: path.section),
            offset: Double(top - first.minY)
        )
    }

    /// How far down the list a row on screen starts; `nil` for one that
    /// is not on screen or near it.
    func place(ofRow index: Int, in section: Int) -> Double? {
        guard let collection = find() as? UICollectionView, section >= 0, index >= 0,
              section < collection.numberOfSections, index < collection.numberOfItems(inSection: section),
              let cell = collection.cellForItem(at: IndexPath(item: index, section: section)) else { return nil }
        return Double(cell.frame.minY)
    }
    #endif
}

#if os(macOS)
private struct ScrollViewProbe: NSViewRepresentable {
    let tracker: ScrollTracker

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        tracker.probe = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        tracker.probe = view
    }
}
#else
private struct ScrollViewProbe: UIViewRepresentable {
    let tracker: ScrollTracker

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        tracker.probe = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        tracker.probe = view
    }
}
#endif
