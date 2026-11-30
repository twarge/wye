import GitKit
import Testing
@testable import WyeUI

/// A double-click on a commit checks out the local branch at it, the main
/// branch first among several, rather than leaving HEAD detached.
@Suite struct CommitDoubleClickTests {
    private let here = OID(hex: String(repeating: "a", count: 40))!
    private let elsewhere = OID(hex: String(repeating: "b", count: 40))!

    private func local(_ name: String, at target: OID, upstream: String? = nil, worktree: String? = nil) -> Branch {
        Branch(id: "refs/heads/\(name)", name: name, target: target,
               upstream: upstream.map { Branch.Upstream(name: $0, ahead: 0, behind: 0) }, worktreePath: worktree)
    }

    private func choice(_ branches: [Branch], main: String? = nil) -> String? {
        RepositoryModel.branchToCheckOut(at: here, among: branches, main: main)?.name
    }

    @Test func noBranchAtTheCommitLeavesItToTheCommit() {
        let remote = Branch(id: "refs/remotes/origin/main", name: "origin/main", target: here, isRemote: true)
        #expect(choice([local("main", at: elsewhere), remote]) == nil)
    }

    @Test func theOnlyBranchAtTheCommitIsChosen() {
        #expect(choice([local("topic", at: here), local("main", at: elsewhere)], main: "refs/heads/main") == "topic")
    }

    @Test func theMainBranchComesFirstAmongSeveral() {
        let branches = [local("alpha", at: here), local("trunk", at: here), local("zeta", at: here)]
        #expect(choice(branches, main: "refs/heads/trunk") == "trunk")
    }

    @Test func aRemoteMainBranchChoosesTheBranchThatTracksIt() {
        let branches = [local("alpha", at: here), local("work", at: here, upstream: "origin/trunk")]
        #expect(choice(branches, main: "refs/remotes/origin/trunk") == "work")
    }

    @Test func mainThenMasterBeforeTheMainBranchIsKnown() {
        #expect(choice([local("alpha", at: here), local("master", at: here), local("main", at: here)]) == "main")
        #expect(choice([local("alpha", at: here), local("master", at: here)]) == "master")
    }

    @Test func otherwiseTheFirstByName() {
        #expect(choice([local("topic-10", at: here), local("topic-2", at: here)], main: "refs/heads/main") == "topic-2")
    }

    @Test func aBranchCheckedOutInAnotherWorktreeIsPassedOver() {
        let branches = [local("main", at: here, worktree: "/tmp/other"), local("topic", at: here)]
        #expect(choice(branches, main: "refs/heads/main") == "topic")
        #expect(choice([local("main", at: here, worktree: "/tmp/other")]) == nil)
    }
}
