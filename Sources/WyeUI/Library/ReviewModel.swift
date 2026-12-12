import Foundation
import GitKit
import Observation

/// A local branch, other than the checked-out one, whose upstream has
/// commits it lacks: something to pull that the checked-out branch's own
/// count does not show.
struct BranchToPull: Identifiable, Hashable, Sendable, Codable {
    /// The branch as people write it: `release`.
    var name: String
    /// Its upstream's name: `origin/release`.
    var upstream: String
    /// How many commits the upstream has that the branch lacks.
    var behind: Int

    var id: String { name }

    /// What it has to pull, said in full: "“release” has 3 commits to pull
    /// from origin/release".
    var pullSentence: String {
        "“\(name)” has \(RepositoryReview.count(behind, "commit")) to pull from \(upstream)"
    }

    /// The local branches of a repository that are behind their upstreams,
    /// as of the last fetch, leaving out the checked-out one: the Review
    /// says that one's commits itself. A branch that is only ahead of its
    /// upstream is not among them.
    static func others(in snapshot: RepositorySnapshot) -> [BranchToPull] {
        snapshot.branches.compactMap { branch in
            guard !branch.isHead, !branch.isRemote, let upstream = branch.upstream, upstream.behind > 0 else {
                return nil
            }
            return BranchToPull(name: branch.name, upstream: upstream.name, behind: upstream.behind)
        }
    }
}

/// One repository as the list of repositories shows it: where its `HEAD`
/// is, and its reasons to be looked at. Those are work that exists only on
/// this device (what is not committed, and the commits its upstream lacks),
/// the commits there are to pull, on its branch or another, the active
/// branches whose checks failed, and the pull requests that wait for the
/// account's review.
struct RepositoryReview: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var name: String
    /// The checked-out branch; `nil` when `HEAD` is detached.
    var branch: String?
    /// The upstream's name, `origin/main`; `nil` when the branch has none.
    var upstream: String?
    var hasRemote: Bool
    var entries: [StatusEntry]
    /// The newest unpushed commits, at most `ReviewModel.commitLimit`.
    var commits: [Commit]
    /// How many commits are unpushed, shown or not.
    var ahead: Int
    /// How many commits the upstream has that the branch lacks, as of the
    /// last fetch.
    var behind: Int
    /// When the newest of the changed files was last written: an edit to a
    /// file already listed as changed shows here, where `entries` stays the same.
    var lastModified: Date? = nil
    /// The other local branches whose upstreams have commits they lack.
    var otherBranches: [BranchToPull] = []
    /// The open pull requests that ask the signed-in account for review, as
    /// the repository's hosting service last said. Empty until it answers,
    /// and where no account is signed in.
    var reviewRequests: [ReviewRequest] = []
    /// Whether the service has more of them than were read.
    var hasMoreReviewRequests = false
    /// The active branches whose newest pushed commits failed their checks,
    /// as the repository's hosting services last said. Empty until they
    /// answer, and where no account is signed in.
    var failedChecks: [FailedCheck] = []
    /// How the checks of each active branch's newest pushed commit stand,
    /// for the branches that have any, as the repository's hosting
    /// services last said: failed, running or waiting, passed or skipped.
    var checkStates: [BranchCheckState] = []
    /// The commit `HEAD` is detached at, abbreviated; `nil` on a branch.
    var detachedAt: String? = nil
    /// When something last reached the upstream of one of its branches:
    /// pushed from here, as the reflogs say, or committed, by the newest
    /// commit the upstreams have as of the last fetch. `nil` when no
    /// branch has an upstream.
    var lastPushed: Date? = nil

    /// How the active branches' checks stand together: failed where any
    /// failed, else running while any runs or waits, else passed. `nil`
    /// where none has checks, or the services have not said.
    var checksStatus: CheckStatus? {
        CheckStatus.merged(checkStates.map(\.status))
    }

    /// How each active branch's checks stand, the worst first: "Checks
    /// failed on “main”, running or waiting on “topic” and passed on 3
    /// branches". `nil` where none has checks.
    var checksSentence: String? {
        let parts = [CheckStatus.failure, .pending, .success, .neutral].compactMap { status -> String? in
            let branches = checkStates.filter { $0.status == status }.map(\.branch)
            guard let first = branches.first else { return nil }
            let place = branches.count == 1 ? "“\(first)”" : "\(branches.count) branches"
            let state = switch status {
            case .failure: "failed"
            case .pending: "running or waiting"
            case .success: "passed"
            case .neutral: "skipped or cancelled"
            }
            return "\(state) on \(place)"
        }
        guard let last = parts.last else { return nil }
        let listed = parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
        return "Checks " + listed
    }

    /// Whether an active branch's checks are still running or waiting.
    var hasRunningChecks: Bool {
        checkStates.contains { $0.status == .pending }
    }

    /// A branch with commits and a remote to publish to, but no upstream.
    var isUnpublished: Bool {
        branch != nil && upstream == nil && hasRemote
    }

    /// Whether the checked-out branch has work that exists only on this
    /// device.
    var hasWork: Bool {
        !entries.isEmpty || ahead > 0 || isUnpublished
    }

    /// Whether the repository has something to look at, which its row then
    /// says and folds away: its work, commits to pull, another branch with
    /// commits to pull, an active branch whose checks failed, or a pull
    /// request to review. Unpushed commits on a branch that is not checked
    /// out are not among them.
    var needsAttention: Bool {
        hasWork || behind > 0 || !otherBranches.isEmpty || !failedChecks.isEmpty || !reviewRequests.isEmpty
    }

    /// Whether `query` names the repository, a branch, a changed file, a
    /// commit or a pull request. An empty query matches everything.
    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return name.localizedStandardContains(query)
            || (branch ?? detachedAt)?.localizedStandardContains(query) == true
            || hasFoldedMatch(for: query)
    }

    /// Whether `query` names something the row folds away, so that a search
    /// opens the row on what it found: a changed file, an unpushed commit,
    /// another branch, or a pull request. Not for an empty query.
    func hasFoldedMatch(for query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return false }
        return entries.contains { $0.path.localizedStandardContains(query) }
            || commits.contains { $0.summary.localizedStandardContains(query) }
            || otherBranches.contains { $0.name.localizedStandardContains(query) }
            || failedChecks.contains { $0.branch.localizedStandardContains(query) }
            || reviewRequests.contains { $0.matches(query) }
    }

    /// What its row says of it, folded away: "3 files changed · 2 staged ·
    /// 1 unpushed commit · 4 commits to pull · checks failed on main ·
    /// 1 pull request to review".
    var summary: String {
        var parts: [String] = []
        let files = entries.count
        if files > 0 { parts.append("\(files) \(files == 1 ? "file" : "files") changed") }
        let conflicted = entries.count(where: \.isConflicted)
        if conflicted > 0 { parts.append("\(conflicted) conflicted") }
        let staged = entries.count { $0.staged != nil }
        if staged > 0 { parts.append("\(staged) staged") }
        if ahead > 0 { parts.append(Self.count(ahead, "unpushed commit")) }
        if isUnpublished { parts.append("branch not published") }
        if behind > 0 { parts.append(Self.count(behind, "commit") + " to pull") }
        if let first = otherBranches.first {
            // One branch by its name, several by how many.
            let branches = otherBranches.count == 1 ? first.name : "\(otherBranches.count) other branches"
            parts.append(Self.count(otherBranches.reduce(0) { $0 + $1.behind }, "commit") + " to pull on " + branches)
        }
        if let first = failedChecks.first {
            // One branch by its name, several by how many.
            parts.append("checks failed on " + (failedChecks.count == 1 ? first.branch : "\(failedChecks.count) branches"))
        }
        if let first = reviewRequests.first {
            let term = first.kind.pullRequestTerm.lowercased()
            let more = hasMoreReviewRequests ? "+" : ""
            parts.append("\(reviewRequests.count)\(more) \(reviewRequests.count == 1 && !hasMoreReviewRequests ? term : term + "s") to review")
        }
        return parts.isEmpty ? "Committed and pushed" : parts.joined(separator: " · ")
    }

    /// What the checked-out branch has to pull, said in full: "2 commits to
    /// pull from origin/main". `nil` when it has nothing.
    var pullSentence: String? {
        behind > 0 ? Self.count(behind, "commit") + " to pull from " + (upstream ?? "its remote") : nil
    }

    /// "1 commit", "3 commits".
    static func count(_ count: Int, _ noun: String) -> String {
        "\(count) \(count == 1 ? noun : noun + "s")"
    }
}

/// Reads every listed repository for the list of repositories: a few at a
/// time, off the main thread, each shown as soon as it is read. Each
/// repository's hosting services are asked, meanwhile and a few at a time,
/// for the pull requests that wait for the account's review and for the
/// checks of its active branches.
///
/// The app has one, `shared`, for every window's list: a list is made anew
/// each time it is shown, and opens with what the last one knew. That is
/// kept between launches too, so the list is whole from the start and the
/// repositories are read again behind it.
@MainActor
@Observable
final class ReviewModel {
    /// The one every window's list of repositories shows.
    static let shared = ReviewModel(board: .shared, store: SavedReviews.standard)

    private(set) var reviews: [UUID: RepositoryReview] = [:]
    /// The repositories whose folders are gone, or hold no repository now.
    private(set) var missing: Set<UUID> = []
    /// Whether the repositories are being read. Not set for the services'
    /// answers, which the list does not wait for.
    private(set) var isLoading = false
    /// Whether every listed repository has been read once, so that the
    /// list can say that nothing wants looking at.
    private(set) var hasLoaded = false
    /// Repositories being pushed or pulled from the list.
    private(set) var transferring: Set<UUID> = []

    /// Each repository's remotes, as last read: where its pull requests
    /// and its checks are.
    @ObservationIgnored private var remotes: [UUID: [Remote]] = [:]
    /// Each repository's active branches' tips, as last read.
    @ObservationIgnored private var tips: [UUID: [BranchTip]] = [:]
    private let requests: ReviewRequests
    private let checks: ReviewChecks
    private let board: RepositoryStatusBoard?
    /// Where what is known is kept between launches; `nil` keeps nothing.
    private let store: CachedFile<SavedReviews>?
    /// The read under way, which serves whoever asks for the same meanwhile.
    @ObservationIgnored private var underWay: Load?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    static let commitLimit = 30
    /// How many repositories are read at once. Reading one is mostly
    /// looking through its files, which several can do side by side; more
    /// than a few gain little, and take the disk from an opening window.
    nonisolated static let concurrentReads = 4

    private struct Load {
        var ids: [UUID]
        var asksAgain: Bool
        var task: Task<Void, Never>
    }

    /// - Parameters:
    ///   - requests: Who asks the hosting services for pull requests to
    ///     review, and keeps their answers.
    ///   - checks: Who asks them how the checks of branch tips stand;
    ///     `nil` for the one that asks as `requests` does.
    ///   - board: Where each repository's status goes as it is read, for
    ///     the widgets, the menu bar and the Finder; `nil` tells no one.
    ///   - store: Where what is known is kept between launches, and read
    ///     from now; `nil` starts knowing nothing and keeps nothing.
    init(
        requests: ReviewRequests = .shared, checks: ReviewChecks? = nil, board: RepositoryStatusBoard? = nil,
        store: CachedFile<SavedReviews>? = nil
    ) {
        self.requests = requests
        self.checks = checks ?? requests.checks
        self.board = board
        self.store = store
        if let saved = store?.load(), saved.version == SavedReviews.currentVersion {
            reviews = Dictionary(saved.reviews.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            missing = Set(saved.missing)
        }
    }

    /// Whether each of these repositories has been read, in this run or,
    /// as kept from it, an earlier one.
    func knows(_ ids: [UUID]) -> Bool {
        hasLoaded || ids.allSatisfy { reviews[$0] != nil || missing.contains($0) }
    }

    /// The repositories with something to look at, by name.
    var needingAttention: [RepositoryReview] {
        reviews.values.filter(\.needsAttention)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Reads every repository, then returns once the services have
    /// answered too.
    ///
    /// - Parameter asksAgain: Whether to ask the services again whatever
    ///   they said lately, as when the user pulls to refresh.
    ///
    /// One read serves every list that asks for it: a second window's list,
    /// asking while the first's is read, waits for that one. A read once
    /// begun is finished, whether or not the list that asked is still on
    /// screen, so that the next list to open has it.
    func load(_ bookmarks: [RepositoryBookmark], from library: RepositoryLibrary, asksAgain: Bool = false) async {
        let ids = bookmarks.map(\.id)
        while let current = underWay {
            await current.task.value
            if current.ids == ids, current.asksAgain || !asksAgain { return }
        }
        let task = Task {
            await readAll(bookmarks, from: library, asksAgain: asksAgain)
            // Before it is over, so that nobody waits for one that is.
            underWay = nil
        }
        underWay = Load(ids: ids, asksAgain: asksAgain, task: task)
        await task.value
    }

    private func readAll(_ bookmarks: [RepositoryBookmark], from library: RepositoryLibrary, asksAgain: Bool) async {
        isLoading = true
        defer { isLoading = false }
        let listed = Set(bookmarks.map(\.id))
        for id in reviews.keys where !listed.contains(id) { set(nil, for: id) }
        for id in remotes.keys where !listed.contains(id) { remotes[id] = nil }
        for id in tips.keys where !listed.contains(id) { tips[id] = nil }
        if !missing.isSubset(of: listed) {
            missing.formIntersection(listed)
            scheduleSave()
        }
        board?.retain(listed)
        // A repository read, by its identifier; `nil` when a service answered.
        await withTaskGroup(of: UUID?.self) { group in
            var waiting = bookmarks.makeIterator()
            var reading = 0
            while reading < Self.concurrentReads, let bookmark = waiting.next() {
                group.addTask { await self.read(bookmark, from: library); return bookmark.id }
                reading += 1
            }
            while reading > 0, let finished = await group.next() {
                guard let id = finished else { continue }
                reading -= 1
                // Asked while the other repositories are read.
                group.addTask { await self.lookUpReviewRequests(for: id, asksAgain: asksAgain); return nil }
                group.addTask { await self.lookUpChecks(for: id, asksAgain: asksAgain); return nil }
                if let bookmark = waiting.next() {
                    group.addTask { await self.read(bookmark, from: library); return bookmark.id }
                    reading += 1
                }
            }
            hasLoaded = true
            isLoading = false
        }
    }

    /// Shows what is known of a repository now, or with `nil` that nothing
    /// is. Only when that differs: a list read again with nothing changed
    /// is not laid out again.
    private func set(_ review: RepositoryReview?, for id: UUID) {
        guard reviews[id] != review else { return }
        reviews[id] = review
        scheduleSave()
    }

    private func setMissing(_ isMissing: Bool, for id: UUID) {
        guard missing.contains(id) != isMissing else { return }
        if isMissing { missing.insert(id) } else { missing.remove(id) }
        scheduleSave()
    }

    /// Keeps what is known for the next launch: once, a moment after the
    /// last of a run of changes.
    private func scheduleSave() {
        guard let store else { return }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            let saved = SavedReviews(
                reviews: self.reviews.values.sorted { $0.id.uuidString < $1.id.uuidString }, missing: self.missing.sorted { $0.uuidString < $1.uuidString }
            )
            await Task.detached(priority: .utility) { store.save(saved) }.value
        }
    }

    func load(_ bookmark: RepositoryBookmark, from library: RepositoryLibrary) async {
        await read(bookmark, from: library)
        await lookUpReviewRequests(for: bookmark.id, asksAgain: false)
        await lookUpChecks(for: bookmark.id, asksAgain: false)
    }

    /// Reads one repository from its folder. Its pull requests and failed
    /// checks are the ones last heard of, until the services are asked.
    private func read(_ bookmark: RepositoryBookmark, from library: RepositoryLibrary) async {
        let id = bookmark.id
        guard let access = try? library.access(to: bookmark) else {
            forget(id, isMissing: true)
            return
        }
        let (name, url) = (bookmark.name, access.url)
        let (reading, isMissing) = await Task.detached(priority: .userInitiated) { () -> (Reading?, Bool) in
            guard Repository.exists(at: url) else { return (nil, true) }
            let layout = RepositoryInterfaceState.storedLayout(of: id)
            return (try? await Self.read(at: url, id: id, name: name, layout: layout), false)
        }.value
        // Held until the read is done: the folder is only open while it is.
        withExtendedLifetime(access) {}
        guard var reading else {
            forget(id, isMissing: isMissing)
            return
        }
        if let heard = reviews[id] {
            reading.review.reviewRequests = heard.reviewRequests
            reading.review.hasMoreReviewRequests = heard.hasMoreReviewRequests
            // Only of commits that are still tips: a push moves a branch on.
            let commits = Set(reading.tips.map(\.commit))
            reading.review.failedChecks = heard.failedChecks.filter { commits.contains($0.commit) }
            reading.review.checkStates = heard.checkStates.filter { commits.contains($0.commit) }
        }
        set(reading.review, for: id)
        remotes[id] = reading.remotes
        tips[id] = reading.tips
        setMissing(false, for: id)
        if let board {
            board.record(reading.status)
            FinderStatusPublisher.publish(
                id: id, name: name, root: url, branch: reading.status.branch, entries: reading.review.entries
            )
        }
    }

    /// A repository that could not be read: nothing is known of it.
    private func forget(_ id: UUID, isMissing: Bool) {
        set(nil, for: id)
        remotes[id] = nil
        tips[id] = nil
        setMissing(isMissing, for: id)
    }

    /// Takes how many times the accounts have changed, so that a service
    /// which refused one is asked again once another is signed in.
    func accountsChanged(to count: Int) {
        requests.accountsChanged(to: count)
    }

    /// Asks a repository's hosting services for the pull requests that wait
    /// for the account's review, and shows them. A service that cannot be
    /// asked, or fails, leaves what it last said.
    private func lookUpReviewRequests(for id: UUID, asksAgain: Bool) async {
        guard let remotes = remotes[id], !remotes.isEmpty else {
            show(.none, for: id)
            return
        }
        // A service that never answered leaves what the list kept of it
        // from an earlier run.
        guard let answer = await requests.heardReviewRequests(for: remotes, asksAgain: asksAgain) else { return }
        // Not shown where the repository's remotes changed while it was asked.
        guard !Task.isCancelled, self.remotes[id] == remotes else { return }
        show(answer, for: id)
    }

    private func show(_ answer: ReviewRequests.Answer, for id: UUID) {
        guard var review = reviews[id],
              review.reviewRequests != answer.requests || review.hasMoreReviewRequests != answer.hasMore else { return }
        review.reviewRequests = answer.requests
        review.hasMoreReviewRequests = answer.hasMore
        set(review, for: id)
    }

    /// Asks a repository's hosting services how the checks of its active
    /// branches' tips stand, and shows them.
    private func lookUpChecks(for id: UUID, asksAgain: Bool) async {
        guard let remotes = remotes[id], let tips = tips[id], !remotes.isEmpty, !tips.isEmpty else {
            show(BranchChecks(), for: id)
            return
        }
        guard let heard = await checks.heardChecks(for: remotes, tips: tips, asksAgain: asksAgain) else { return }
        // Not shown where the repository's remotes or branches changed while it was asked.
        guard !Task.isCancelled, self.remotes[id] == remotes, self.tips[id] == tips else { return }
        show(heard, for: id)
    }

    private func show(_ checks: BranchChecks, for id: UUID) {
        guard var review = reviews[id],
              review.failedChecks != checks.failed || review.checkStates != checks.states else { return }
        review.failedChecks = checks.failed
        review.checkStates = checks.states
        set(review, for: id)
    }

    /// Takes what a hosting service has just told an open repository's
    /// history about commits' checks, and shows it in every repository
    /// with an active branch at one of those commits: a failure that the
    /// history has seen cleared is cleared in the list too, at once.
    ///
    /// - Parameters:
    ///   - statuses: By commit; `nil` where nothing ran for it.
    ///   - key: The repository on the service, as `CheckSource.key`.
    func heardChecks(_ statuses: [OID: CheckStatus?], from key: String, at date: Date) async {
        let news = checks.take(statuses, from: key, heardAt: date)
        guard !news.isEmpty else { return }
        let ids = tips.filter { $0.value.contains { news.contains($0.commit) } }.map(\.key)
        for id in ids {
            await lookUpChecks(for: id, asksAgain: false)
        }
    }

    /// Whether any repository's checks are still running or waiting, whose
    /// answers age within minutes: a list on screen asks after them again.
    var hasRunningChecks: Bool {
        reviews.values.contains(where: \.hasRunningChecks)
    }

    /// Asks again how the checks stand in the repositories where some were
    /// still running or waiting, where those answers have aged.
    func refreshRunningChecks() async {
        let ids = reviews.values.filter(\.hasRunningChecks).map(\.id)
        for id in ids {
            await lookUpChecks(for: id, asksAgain: false)
        }
    }

    /// Shows a repository as being pushed or pulled while `work` runs, in
    /// every window's list, then reads it again. Nothing runs when it is
    /// being pushed or pulled already.
    func transfer(_ bookmark: RepositoryBookmark, in library: RepositoryLibrary, by work: () async -> Void) async {
        guard transferring.insert(bookmark.id).inserted else { return }
        defer { transferring.remove(bookmark.id) }
        await work()
        await load(bookmark, from: library)
    }

    /// What one read of a repository's folder gives.
    struct Reading: Sendable {
        var review: RepositoryReview
        /// Where each remote is: enough to ask its service.
        var remotes: [Remote]
        /// The active branches' tips, whose checks are asked about.
        var tips: [BranchTip]
        /// The same reading as the widgets and the menu bar show it.
        var status: RepositoryStatusSummary
    }

    /// What is read of a repository in its folder: nothing is asked of a
    /// remote, so what is to pull is as of the last fetch.
    ///
    /// - Parameter layout: Which of its branches the sidebar has archived
    ///   by hand, which are then not among the active ones.
    nonisolated static func read(
        at url: URL, id: UUID, name: String, layout: RepositoryInterfaceState.Stored = .init()
    ) async throws -> Reading {
        let repository = try Repository(at: url)
        // In one turn; and without looking through each submodule's working
        // tree for the snapshot, which the status does anyway and nothing
        // here reads from the snapshot: that alone was half of a read.
        let (snapshot, entries) = try await repository.read { repository in
            (try repository.snapshot(scanningSubmodules: false), try repository.status())
        }
        let head = snapshot.branches.first { $0.isHead }
        var commits: [Commit] = []
        if let head, let upstream = head.upstream, upstream.ahead > 0 {
            let options = HistoryOptions(hiddenReferences: ["refs/remotes/" + upstream.name])
            let cursor = try await repository.openHistory(.reference(head.id), options: options)
            commits = (try? await repository.nextCommits(from: cursor, limit: commitLimit)) ?? []
            await repository.closeHistory(cursor)
        }
        var branch: String?
        var detachedAt: String?
        switch snapshot.head {
        case .branch(let name, _), .unborn(let name):
            branch = name.hasPrefix("refs/heads/") ? String(name.dropFirst("refs/heads/".count)) : name
        case .detached(let commit):
            detachedAt = commit.abbreviated()
        }
        // Only where each remote is: its branches are not needed to ask its service.
        let remotes = snapshot.remotes.map { Remote(name: $0.name, url: $0.url, branches: []) }
        // Tips are only worth working out where there is a service to ask;
        // the upstreams' commits are dated anyway, for when one was pushed.
        let hasService = !HostingTarget.targets(for: remotes).isEmpty
        let upstreams = BranchTip.upstreamCommits(in: snapshot)
        let dates = await repository.commitDates(
            of: hasService ? BranchTip.commitsToDate(in: snapshot) : Set(upstreams.values)
        )
        let tips = hasService ? BranchTip.active(in: snapshot, layout: layout, dates: dates) : []
        let pushed = await repository.lastPush(to: upstreams.keys.map { "refs/remotes/" + $0 })
        let committed = upstreams.values.compactMap { dates[$0] }
        let review = RepositoryReview(
            id: id, name: name, branch: branch, upstream: head?.upstream?.name,
            hasRemote: !snapshot.remotes.isEmpty, entries: entries, commits: commits,
            ahead: head?.upstream?.ahead ?? 0, behind: head?.upstream?.behind ?? 0,
            lastModified: lastModified(of: entries, in: url),
            otherBranches: BranchToPull.others(in: snapshot), detachedAt: detachedAt,
            lastPushed: (committed + [pushed].compactMap(\.self)).max()
        )
        let status = RepositoryStatusSummary(snapshot: snapshot, hasUncommittedChanges: !entries.isEmpty, id: id, name: name)
        return Reading(review: review, remotes: remotes, tips: tips, status: status)
    }

    /// The newest of the changed files' modification dates, for the first
    /// few hundred: enough to tell that something was edited.
    private nonisolated static func lastModified(of entries: [StatusEntry], in root: URL) -> Date? {
        entries.prefix(300).compactMap { entry in
            try? root.appending(path: entry.path).resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
        }.max()
    }
}
