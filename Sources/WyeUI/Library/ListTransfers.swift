import Foundation
import GitKit
import Observation

/// Push and Pull from the list of repositories, as the repository's own
/// window does them: the repository is opened for it, the Push or the Pull
/// sheet says what goes where, and it runs with a spinner on the row and
/// its prompts over the window. One per window, kept by its
/// `WindowActions`, so that a push or a pull goes on asking for what it
/// needs while the window turns to a repository.
///
/// The repository is opened afresh even where a window has it open: that
/// window's prompts would show over it, perhaps behind this one. It counts
/// as open while the push or the pull runs, so that intents and background
/// fetches leave it be, and the windows that have it open read it again
/// after.
@MainActor
@Observable
final class ListTransfers {
    enum Kind: Sendable {
        case push, pull

        /// What it is called in a notice's title.
        var title: String {
            switch self {
            case .push: "Push"
            case .pull: "Pull"
            }
        }
    }

    /// A repository opened for its Push or its Pull sheet.
    struct Choice: Identifiable {
        var kind: Kind
        var repository: RepositoryModel

        var id: UUID { repository.id }
    }

    /// The repository whose Push or Pull sheet is on screen.
    var choosing: Choice?
    /// The repositories opened for pushes and pulls under way, whose
    /// prompts the window shows.
    private(set) var running: [RepositoryModel] = []
    /// Repositories being opened for one, so a second click waits.
    @ObservationIgnored private var opening: Set<UUID> = []

    private let reviews: ReviewModel

    init(reviews: ReviewModel = .shared) {
        self.reviews = reviews
    }

    /// Opens a repository and shows its Push or its Pull sheet, or with
    /// `straightAway` pushes or pulls its checked-out branch where the
    /// sheet would start. Refused while a window is busy with it; what goes
    /// wrong is said in `notices`.
    func choose(
        _ kind: Kind, of bookmark: RepositoryBookmark, in library: RepositoryLibrary, notices: NoticeCenter,
        straightAway: Bool = false
    ) async {
        let id = bookmark.id
        guard choosing == nil, !reviews.transferring.contains(id), opening.insert(id).inserted else { return }
        defer { opening.remove(id) }
        if let activity = OpenRepositories.activity(for: id) {
            notices.post(Notice(
                .information, title: "“\(bookmark.name)” Is Busy", message: IntentPhrasing.busy(bookmark.name, activity: activity)
            ))
            return
        }
        let repository: RepositoryModel
        do {
            repository = try RepositoryModel(bookmark: bookmark, access: library.access(to: bookmark))
        } catch {
            notices.post(error, during: "\(kind.title) “\(bookmark.name)”")
            return
        }
        // Its references, which are all the sheets read: the working copy
        // can wait for the refresh that ends the push or the pull.
        repository.beginLoading()
        await repository.finishLoading()
        guard repository.snapshot != nil else {
            // `refresh()` says why it could not be read.
            await repository.refresh()
            for notice in Self.notices(said: repository.notices.notices, name: bookmark.name) {
                notices.post(notice)
            }
            return
        }
        switch kind {
        case .push:
            if straightAway, let request = repository.defaultPushRequest {
                await run(request, on: repository, in: library, notices: notices)
                return
            }
        case .pull:
            // Straight away only where there is an upstream to pull;
            // without one the sheet is where a branch is chosen.
            if straightAway, repository.currentBranch?.upstream != nil {
                await run(PullChoice(), on: repository, in: library, notices: notices)
                return
            }
        }
        choosing = Choice(kind: kind, repository: repository)
    }

    /// Runs the push settled on, then says in `notices` how it went, and
    /// has the list and any window with the repository open read it again.
    func run(_ request: PushRequest, on repository: RepositoryModel, in library: RepositoryLibrary, notices: NoticeCenter) async {
        let name = repository.name
        await run(on: repository, in: library, notices: notices) {
            await repository.push(request) == nil ? Self.pushed(request, name: name) : nil
        }
    }

    /// Runs the pull settled on, then says in `notices` how it went, and
    /// has the list and any window with the repository open read it again.
    func run(_ choice: PullChoice, on repository: RepositoryModel, in library: RepositoryLibrary, notices: NoticeCenter) async {
        let name = repository.name
        await run(on: repository, in: library, notices: notices) {
            let branch = repository.currentBranch?.name ?? "the branch"
            let before = repository.snapshot?.head.target
            guard let outcome = await repository.pull(choice) else { return nil }
            var gained = 0
            if let before {
                gained = (try? await repository.repository.headCommitCount(notIn: before)) ?? 0
            }
            return Self.pulled(outcome.result, gained: gained, branch: branch, name: name)
        }
    }

    /// Runs a push or a pull on the repository opened for it, which counts
    /// as open meanwhile, then posts what the repository said of it.
    /// `work` returns what to say when it went and the repository said
    /// nothing of the kind; `nil` when it failed, which the repository
    /// said, or was declined by the user at a prompt, who knows.
    private func run(
        on repository: RepositoryModel, in library: RepositoryLibrary, notices: NoticeCenter,
        _ work: () async -> Notice?
    ) async {
        let name = repository.name
        await reviews.transfer(repository.bookmark, in: library) {
            running.append(repository)
            OpenRepositories.add(repository)
            let went = await work()
            OpenRepositories.remove(repository)
            running.removeAll { $0 === repository }
            let said = Self.notices(said: repository.notices.notices, name: name)
            for notice in said {
                notices.post(notice)
            }
            if let went, !said.contains(where: { $0.kind == .success }) {
                notices.post(went)
            }
            for model in OpenRepositories.models(for: repository.id) {
                await model.refresh()
            }
        }
    }

    /// What a repository opened for a push or a pull said, oldest first, to
    /// post in the list's window: each named after the repository, which
    /// the window does not show.
    static func notices(said: [Notice], name: String) -> [Notice] {
        said.reversed().map { notice in
            var notice = notice
            if notice.kind == .failure, let operation = notice.operation {
                notice.title = NoticeText.failureTitle(for: "\(operation) “\(name)”")
            } else if notice.title == "Pushed" {
                // The server's offer of a page to open.
                notice.title = "Pushed “\(name)”"
            } else {
                notice.title += " in “\(name)”"
            }
            return notice
        }
    }

    /// That a push went, when the server had nothing to say about it.
    static func pushed(_ request: PushRequest, name: String) -> Notice {
        let branch = RepositoryModel.displayName(ofReference: request.branch)
        let destination = "\(request.target.remote)/\(request.target.branch)"
        let verb = request.force ? "Force pushed" : request.setsUpstream ? "Published" : "Pushed"
        let tags = request.includingTags ? ", with every tag" : ""
        return Notice(.success, title: "Pushed “\(name)”", message: "\(verb) “\(branch)” to “\(destination)”\(tags).")
    }

    /// That a pull went, and what it brought. `nil` for one that stopped on
    /// conflicts, which the repository says itself.
    ///
    /// - Parameter gained: How many commits the branch has that it did not
    ///   have before; a merge's own commit is one of them.
    static func pulled(_ result: PullResult, gained: Int, branch: String, name: String) -> Notice? {
        let message: String
        switch result {
        case .upToDate:
            message = "“\(branch)” was already up to date."
        case .fastForwarded:
            message = "Pulled \(RepositoryReview.count(gained, "commit")) into “\(branch)”."
        case .merged:
            message = "Merged \(RepositoryReview.count(max(gained - 1, 0), "commit")) into “\(branch)”."
        case .rebased:
            message = "Rebased “\(branch)” onto the commits pulled."
        case .conflicts, .rebaseStopped:
            return nil
        }
        return Notice(.success, title: "Pulled “\(name)”", message: message)
    }
}
