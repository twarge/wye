import Foundation
import Testing
@testable import GitKit

@Suite struct SessionTextTests {
    @Test func aPushSaysWhatGoesWhere() {
        #expect(SessionText.push(["refs/heads/topic:refs/heads/topic"], remote: "origin", url: "git@example.com:a/b.git") == [
            "Push to origin (git@example.com:a/b.git)",
            "  refs/heads/topic → refs/heads/topic"
        ])
        #expect(SessionText.push(["+refs/heads/topic:refs/heads/main"], remote: "origin", url: nil) == [
            "Push to origin",
            "  refs/heads/topic → refs/heads/main (forced, if the remote has not moved)"
        ])
        #expect(SessionText.push([":refs/heads/gone"], remote: "origin", url: nil).last == "  delete refs/heads/gone")
    }

    @Test func tagsThatGoAlongAreCounted() {
        let tags = (1...6).map { "refs/tags/v\($0):refs/tags/v\($0)" }
        #expect(SessionText.push(["refs/heads/main:refs/heads/main"] + tags, remote: "origin", url: nil) == [
            "Push to origin",
            "  refs/heads/main → refs/heads/main",
            "  and 6 tags"
        ])
        // A tag pushed for itself is named.
        #expect(SessionText.push(["refs/tags/v1:refs/tags/v1"], remote: "origin", url: nil).last
            == "  refs/tags/v1 → refs/tags/v1")
    }

    @Test func aPasswordInAURLIsNotShown() {
        #expect(SessionText.withoutPassword("https://ada:secret@example.com/a/b.git") == "https://example.com/a/b.git")
        #expect(SessionText.withoutPassword("https://token123@example.com/a/b.git") == "https://example.com/a/b.git")
        #expect(SessionText.withoutPassword("ssh://git:secret@example.com/a/b.git") == "ssh://git@example.com/a/b.git")
        #expect(SessionText.withoutPassword("ssh://git@example.com/a/b.git") == "ssh://git@example.com/a/b.git")
        #expect(SessionText.withoutPassword("https://example.com/a@b.git") == "https://example.com/a@b.git")
        #expect(SessionText.withoutPassword("git@example.com:a/b.git") == "git@example.com:a/b.git")
        #expect(SessionText.withoutPassword("../other") == "../other")
    }

    @Test func theTranscriptKeepsNotesAndTheServersWordsInOrder() {
        let transfer = Transfer()
        func hear(_ text: String) {
            Array(text.utf8).withUnsafeBufferPointer { transfer.hear($0) }
        }
        transfer.note("Push to origin")
        hear("Counting objects: 100% (5/5), done.\nhook: no ticket ")
        hear("number\n")
        transfer.note("rejected refs/heads/main: pre-receive hook declined")
        hear("try again\n")
        #expect(transfer.sessionLines == [
            "Push to origin",
            "remote: hook: no ticket number",
            "rejected refs/heads/main: pre-receive hook declined",
            "remote: try again"
        ])
        #expect(transfer.serverOutput == "Counting objects: 100% (5/5), done.\nhook: no ticket number\ntry again\n")
    }
}
