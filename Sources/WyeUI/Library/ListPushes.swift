import Foundation
import GitKit
import Observation

/// Push from the list of repositories, as the repository's own window
/// pushes: the repository is opened for it, the Push sheet says what goes
/// where, and the push runs with a spinner on the row and its credential
/// prompts over the window. One per window, kept by its `WindowActions`,
/// so that a push goes on asking for what it needs while the window turns
/// to a repository.
///
/// The repository is opened afresh even where a window has it open: that
/// window's prompts would show over it, perhaps behind this one. It counts
/// as open while the push runs, so that intents and background fetches
/// leave it be, and the windows that have it open read it again after.
@MainActor
@Observable
final class ListPushes {
    /// The repository whose Push sheet is on screen.
    var choosing: RepositoryModel?
    /// The repositories opened for pushes under way, whose prompts the
    /// window shows.
    private(set) var running: [RepositoryModel] = []
    /// Repositories being opened for a push, so a second click waits.
    @ObservationIgnored private var opening: Set<UUID> = []

    private let reviews: ReviewModel

    init(reviews: ReviewModel = .shared) {
        self.reviews = reviews
    }

    /// Opens a repository and shows its Push sheet, or with `straightAway`
    /// pushes its checked-out branch where the sheet would start. Refused
    /// while a window is busy with it; what goes wrong is said in `notices`.
    func choose(
        _ bookmark: RepositoryBookmark, in library: RepositoryLibrary, notices: NoticeCenter,
        straightAway: Bool = false
    ) async {
        let id = bookmark.id
        guard choosing == nil, !reviews.pushing.contains(id), opening.insert(id).inserted else { return }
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
            notices.post(error, during: "Push “\(bookmark.name)”")
            return
        }
        // Its references, which are all the sheet reads: the working copy
        // can wait for the refresh that ends the push.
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
        if straightAway, let request = repository.defaultPushRequest {
            await run(request, on: repository, in: library, notices: notices)
        } else {
            choosing = repository
        }
    }

    /// Runs the push settled on, then says in `notices` how it went, and
    /// has the list and any window with the repository open read it again.
    func run(_ request: PushRequest, on repository: RepositoryModel, in library: RepositoryLibrary, notices: NoticeCenter) async {
        let name = repository.name
        await reviews.push(repository.bookmark, in: library) {
            running.append(repository)
            OpenRepositories.add(repository)
            let failure = await repository.push(request)
            OpenRepositories.remove(repository)
            running.removeAll { $0 === repository }
            // Declined by the user at a prompt, who knows.
            if failure is CancellationError { return }
            let said = Self.notices(said: repository.notices.notices, name: name)
            for notice in said {
                notices.post(notice)
            }
            if failure == nil, !said.contains(where: { $0.kind == .success }) {
                notices.post(Self.pushed(request, name: name))
            }
            for model in OpenRepositories.models(for: repository.id) {
                await model.refresh()
            }
        }
    }

    /// What a repository opened for a push said, oldest first, to post in
    /// the list's window: each named after the repository, which the
    /// window does not show.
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
}
