import Foundation
import GitKit
import Testing
@testable import WyeUI

@Suite struct NoticeTests {
    @Test func aFailureIsNamedAfterItsOperation() {
        #expect(NoticeText.failureTitle(for: "Push “main”") == "Couldn’t Push “main”")
        #expect(NoticeText.failureTitle(for: nil) == "That Didn’t Work")
        #expect(NoticeText.failureTitle(for: "Operation") == "That Didn’t Work")
        let notice = Notice(RemoteError.nonFastForward(branch: "main"), during: "Push")
        #expect(notice.kind == .failure)
        #expect(notice.title == "Couldn’t Push")
        #expect(notice.message == RemoteError.nonFastForward(branch: "main").localizedDescription)
    }

    @Test func thePushSheetOffersWhereToPush() throws {
        let id = try #require(OID(hex: String(repeating: "a", count: 40)))
        func remote(_ name: String, _ branches: [String]) -> Remote {
            Remote(name: name, url: nil, branches: branches.map {
                Branch(id: "refs/remotes/\(name)/\($0)", name: "\(name)/\($0)", target: id, isRemote: true)
            })
        }
        let remotes = [remote("origin", ["HEAD", "main", "topic"]), remote("fork", ["main"])]
        let choices = PushTarget.choices(
            default: PushTarget(remote: "origin", branch: "topic"), branch: "topic", remotes: remotes
        )
        #expect(choices.map(\.title) == [
            "default (origin/topic)", "origin/main", "fork/topic (new branch)", "fork/main"
        ])
        #expect(choices.map(\.isDefault) == [true, false, false, false])
        #expect(choices[2].target == PushTarget(remote: "fork", branch: "topic"))
        // A branch the remote does not have yet is the default once only.
        #expect(PushTarget.choices(
            default: PushTarget(remote: "origin", branch: "new"), branch: "new", remotes: [remote("origin", ["main"])]
        ).map(\.title) == ["default (origin/new)", "origin/main"])
        #expect(PushTarget.choices(default: PushTarget(remote: "", branch: "main"), branch: "main", remotes: []).isEmpty)
    }

    @Test func thePushSheetSaysWhatWillHappen() {
        #expect(PushSheetText.summary(
            branch: "topic", destination: "“origin/topic”", ahead: nil, isNew: true, pushesTags: false, force: false
        ) == "Creates “origin/topic” from “topic”.")
        #expect(PushSheetText.summary(
            branch: "main", destination: "“origin/main”", ahead: 2, isNew: false, pushesTags: true, force: false
        ) == "Sends 2 commits of “main” to “origin/main”, with every tag in the repository. "
            + "A push that would drop commits on the remote is refused.")
        #expect(PushSheetText.summary(
            branch: "main", destination: "“origin/main”", ahead: 1, isNew: false, pushesTags: false, force: true
        ) == "Sends 1 commit of “main” to “origin/main”.")
        #expect(PushSheetText.summary(
            branch: "main", destination: "“origin/main”", ahead: 0, isNew: false, pushesTags: false, force: false
        ).hasPrefix("“origin/main” already has every commit of “main”."))
        #expect(PushSheetText.summary(
            branch: "main", destination: "“fork/other”", ahead: nil, isNew: false, pushesTags: false, force: false
        ).hasPrefix("Sends “main” to “fork/other”."))
    }

    @Test func thePullSheetSaysWhatWillHappen() {
        #expect(PullSheetText.summary(remote: "origin", source: "origin/main", into: "main", mode: .merge)
            == "Fetches “origin”, then merges “origin/main” into “main”.")
        #expect(PullSheetText.summary(remote: "origin", source: "origin/main", into: "topic", mode: .rebase)
            == "Fetches “origin”, then rebases “topic” onto “origin/main”.")
        #expect(PullSheetText.summary(remote: "origin", source: "origin/main", into: "main", mode: .fastForwardOnly)
            == "Fetches “origin”, then moves “main” forward to “origin/main”. Pulls are set to fast-forward only, "
            + "so it is refused if “main” has commits of its own.")
        #expect(PullSheetText.summary(remote: "fork", source: nil, into: "main", mode: .merge)
            == "No branch of “fork” is known here yet. Fetch it first.")
        #expect(PullSheetText.summary(remote: "", source: nil, into: "main", mode: .merge)
            == "This repository has no remote to pull from.")
        #expect(PullSheetText.summary(remote: "origin", source: "origin/main", into: nil, mode: .merge)
            == "HEAD is detached. Check out a branch to pull into it.")
    }

    @Test func thePullSheetRebasesOrGoesAsTheSettingSays() {
        #expect(PullSheetText.mode(rebases: true, default: .merge) == .rebase)
        #expect(PullSheetText.mode(rebases: true, default: .fastForwardOnly) == .rebase)
        #expect(PullSheetText.mode(rebases: false, default: .rebase) == .merge)
        #expect(PullSheetText.mode(rebases: false, default: .merge) == .merge)
        #expect(PullSheetText.mode(rebases: false, default: .fastForwardOnly) == .fastForwardOnly)
    }

    @Test func thePullSheetStartsOnTheBranchThePullWouldTake() {
        let a = OID(hex: String(repeating: "a", count: 40))!
        let b = OID(hex: String(repeating: "b", count: 40))!
        func branch(_ name: String, at target: OID) -> Branch {
            Branch(id: "refs/remotes/\(name)", name: name, target: target, isRemote: true)
        }
        let origin = Remote(name: "origin", url: nil, branches: [
            branch("origin/HEAD", at: b), branch("origin/alpha", at: a), branch("origin/main", at: b),
            branch("origin/topic", at: a),
        ])
        // The upstream, when it is on the remote.
        #expect(PullSheetText.source(on: origin, upstream: "origin/main", current: "topic") == "refs/remotes/origin/main")
        // Otherwise the branch of the same name: the upstream is on another remote, or there is none.
        #expect(PullSheetText.source(on: origin, upstream: "fork/main", current: "topic") == "refs/remotes/origin/topic")
        #expect(PullSheetText.source(on: origin, upstream: nil, current: "topic") == "refs/remotes/origin/topic")
        // Otherwise the one the remote has checked out, and never its HEAD.
        #expect(PullSheetText.source(on: origin, upstream: nil, current: "mine") == "refs/remotes/origin/main")
        #expect(PullSheetText.source(on: origin, upstream: nil, current: "HEAD") == "refs/remotes/origin/main")
        // Otherwise the first, and nothing where nothing was fetched.
        let fork = Remote(name: "fork", url: nil, branches: [branch("fork/alpha", at: a), branch("fork/beta", at: b)])
        #expect(PullSheetText.source(on: fork, upstream: nil, current: "mine") == "refs/remotes/fork/alpha")
        #expect(PullSheetText.source(on: Remote(name: "new", url: nil, branches: []), upstream: nil, current: "main") == nil)
    }

    @Test func aFailureOffersWhatWouldFixIt() {
        #expect(NoticeText.recoveries(for: RemoteError.nonFastForward(branch: "main")) == [.pull])
        #expect(NoticeText.recoveries(for: RemoteError.remoteMoved(branch: "main")) == [.fetch])
        #expect(NoticeText.recoveries(for: RemoteError.noRemotes) == [.manageRemotes])
        #expect(NoticeText.recoveries(for: RemoteError.sshKeyRequired(host: "example.com", username: "git")) == [.settings])
        #expect(NoticeText.recoveries(for: RepositoryError.identityNotConfigured) == [.settings])
        #expect(NoticeText.recoveries(for: RepositoryError.nothingToCommit) == [.showWorkingCopy])
        #expect(NoticeText.recoveries(for: RemoteError.notOnBranch).isEmpty)
        #expect(NoticeText.recoveries(for: CocoaError(.fileNoSuchFile)).isEmpty)
    }

    @Test func theSameThingSaidAgainCountsInsteadOfPilingUp() {
        var queue = NoticeQueue()
        queue.post(Notice(.failure, title: "Couldn’t Stage", message: "No such file."))
        queue.post(Notice(.information, title: "Published", message: "Done."))
        queue.post(Notice(.failure, title: "Couldn’t Stage", message: "No such file."))
        #expect(queue.notices.map(\.title) == ["Couldn’t Stage", "Published"])
        #expect(queue.notices.map(\.count) == [2, 1])
    }

    @Test func olderNoticesMakeRoom() {
        var queue = NoticeQueue(capacity: 3)
        for number in 1...5 {
            queue.post(Notice(.failure, title: "Failure \(number)", message: ""))
        }
        #expect(queue.notices.map(\.title) == ["Failure 5", "Failure 4", "Failure 3"])
    }

    @Test func aSuccessTakesTheOperationsFailuresAway() {
        var queue = NoticeQueue()
        queue.post(Notice(RemoteError.noRemotes, during: "Push"))
        queue.post(Notice(RemoteError.noRemotes, during: "Fetch"))
        queue.post(Notice(.information, title: "Published", message: "", operation: "Push"))
        queue.resolve(operation: "Push")
        #expect(queue.notices.map(\.title) == ["Published", "Couldn’t Fetch"])
        let first = queue.notices[0].id
        queue.dismiss(first)
        #expect(queue.notices.count == 1)
        queue.dismissAll()
        #expect(queue.notices.isEmpty)
    }

    @MainActor
    @Test func aCancelledOperationSaysNothing() {
        let center = NoticeCenter()
        center.post(CancellationError())
        #expect(center.notices.isEmpty)
        #expect(center.failuresPosted == 0)
        center.post(RemoteError.noRemotes, during: "Fetch")
        center.post(Notice(.success, title: "Pushed", message: ""))
        #expect(center.failuresPosted == 1)
        #expect(center.notices.count == 2)
    }

    @MainActor
    @Test func aPushOffersThePullRequestTheServerSuggests() throws {
        let said = [
            "Create a pull request for 'topic' on GitHub by visiting:",
            "https://github.com/example/app/pull/new/topic"
        ]
        let notice = try #require(RepositoryModel.serverOffer(after: "Push", said: said))
        #expect(notice.kind == .success)
        #expect(notice.recoveries == [
            .open(try #require(URL(string: "https://github.com/example/app/pull/new/topic")), title: "Create Pull Request")
        ])
        #expect(notice.detail == said.joined(separator: "\n"))
        // Only a push: a fetch that mentions a page is not an offer.
        #expect(RepositoryModel.serverOffer(after: "Fetch “origin”", said: said) == nil)
        #expect(RepositoryModel.serverOffer(after: "Push", said: ["Processed 1 reference."]) == nil)
    }

    @MainActor
    @Test func aPushFromTheListNamesTheRepository() throws {
        let link = try #require(URL(string: "https://github.com/example/app/pull/new/topic"))
        // Newest first, as a notice center keeps them.
        let said = [
            Notice(.success, title: "Pushed", message: "", recoveries: [.open(link, title: "Create Pull Request")]),
            Notice(.warning, title: "Some Tags Weren’t Pushed", message: ""),
            Notice(RemoteError.nonFastForward(branch: "main"), during: "Force Push"),
        ]
        let posted = ListTransfers.notices(said: said, name: "app")
        #expect(posted.map(\.title) == ["Couldn’t Force Push “app”", "Some Tags Weren’t Pushed in “app”", "Pushed “app”"])
        #expect(posted.last?.recoveries == said.first?.recoveries)

        let topic = PushRequest(
            branch: "refs/heads/topic", target: PushTarget(remote: "origin", branch: "topic"),
            setsUpstream: true, includingTags: false, force: false
        )
        #expect(ListTransfers.pushed(topic, name: "app").title == "Pushed “app”")
        #expect(ListTransfers.pushed(topic, name: "app").message == "Published “topic” to “origin/topic”.")
        var forced = topic
        forced.setsUpstream = false
        forced.force = true
        forced.includingTags = true
        #expect(ListTransfers.pushed(forced, name: "app").message == "Force pushed “topic” to “origin/topic”, with every tag.")
    }

    @Test func gettingOnWithSomethingElseSendsNoticesOff() {
        let stood = NoticeDismissal.grace + .seconds(1)
        func response(_ action: NoticeDismissal.Action, engaged: Bool = false) -> NoticeDismissal.Response {
            NoticeDismissal.response(to: action, stoodFor: stood, isEngaged: engaged)
        }
        // A click anywhere but on the notices, which are theirs to use.
        #expect(response(.pointer(onNotices: false)) == .dismiss)
        #expect(response(.pointer(onNotices: true)) == .leave)
        // Escape is for the notices alone; any other key goes on to what it was for.
        #expect(response(.escape) == .dismissAndConsume)
        #expect(response(.key(movesFocus: false, isRepeat: false)) == .dismiss)
        // Tab may be on its way to a notice's buttons, and a key held down began before.
        #expect(response(.key(movesFocus: true, isRepeat: false)) == .leave)
        #expect(response(.key(movesFocus: false, isRepeat: true)) == .leave)
        // After a click on a notice, keys are for it: its text, to copy.
        #expect(response(.key(movesFocus: false, isRepeat: false), engaged: true) == .leave)
        #expect(response(.escape, engaged: true) == .dismissAndConsume)
    }

    @Test func aNoticeJustShownIsNotSentOffByWhatWasUnderWay() {
        for action in [NoticeDismissal.Action.pointer(onNotices: false), .escape, .key(movesFocus: false, isRepeat: false)] {
            #expect(NoticeDismissal.response(to: action, stoodFor: .milliseconds(100), isEngaged: false) == .leave)
            #expect(NoticeDismissal.response(to: action, stoodFor: NoticeDismissal.grace, isEngaged: false) != .leave)
        }
    }

    @Test func theListsPushButtonSaysWhatItDoes() {
        var review = RepositoryReview(
            id: UUID(), name: "app", branch: "main", upstream: "origin/main", hasRemote: true,
            entries: [], commits: [], ahead: 1, behind: 0
        )
        #expect(review.pushHelp.hasPrefix("Push 1 commit to origin/main. Shows what will be pushed first"))
        #expect(review.canPush && !review.canPull)
        review.upstream = nil
        #expect(review.pushHelp.hasPrefix("Publish this branch to its remote."))
    }

    @Test func theListsPullButtonSaysWhatItDoes() {
        var review = RepositoryReview(
            id: UUID(), name: "app", branch: "main", upstream: "origin/main", hasRemote: true,
            entries: [], commits: [], ahead: 0, behind: 3
        )
        #expect(review.canPull && !review.canPush)
        #expect(review.pullHelp.hasPrefix("Pull 3 commits from origin/main. Shows what will be pulled first"))
        // What another branch has to pull, a pull here would not bring.
        review.behind = 0
        review.otherBranches = [BranchToPull(name: "release", upstream: "origin/release", behind: 2)]
        #expect(!review.canPull)
    }

    @MainActor
    @Test func aPullFromTheListSaysWhatItBrought() throws {
        let commit = try #require(OID(hex: String(repeating: "a", count: 40)))
        func message(_ result: PullResult, gained: Int) -> String? {
            ListTransfers.pulled(result, gained: gained, branch: "main", name: "app")?.message
        }
        #expect(ListTransfers.pulled(.upToDate, gained: 0, branch: "main", name: "app")?.title == "Pulled “app”")
        #expect(message(.upToDate, gained: 0) == "“main” was already up to date.")
        #expect(message(.fastForwarded(to: commit), gained: 1) == "Pulled 1 commit into “main”.")
        // The merge's own commit is not one of those pulled.
        #expect(message(.merged(commit: commit), gained: 3) == "Merged 2 commits into “main”.")
        #expect(message(.rebased(onto: commit), gained: 4) == "Rebased “main” onto the commits pulled.")
        // The repository says these itself, with what there is to do.
        #expect(message(.conflicts(paths: ["a.txt"]), gained: 0) == nil)
        #expect(message(.rebaseStopped(at: commit, conflicts: ["a.txt"]), gained: 0) == nil)
    }

    @MainActor
    @Test func theLogCountsFailuresNotYetSeen() {
        let log = ActivityLog()
        let fetch = log.begin("Fetch", repository: "app", isBackground: true)
        log.finish(fetch, error: RemoteError.noRemotes)
        let push = log.begin("Push", repository: "app")
        log.finish(push, error: nil, said: ["Processed 1 reference."])
        #expect(log.unseenFailures == 1)
        #expect(log.entries.first?.said == ["Processed 1 reference."])
        log.markSeen()
        #expect(log.unseenFailures == 0)
    }
}
