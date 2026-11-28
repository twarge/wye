import Testing
@testable import WyeUI

/// The clone sheet's Name, which follows the URL until the user types one.
@MainActor
@Suite struct CloneNameTests {
    @Test func namesTheFolderAsGitWould() {
        let forms = [
            "https://example.com/owner/project.git",
            "https://example.com/owner/project",
            "https://example.com/owner/project/",
            "https://user@example.com:8443/owner/project.git",
            "git@example.com:owner/project.git",
            "example.com:project.git",
            "ssh://git@example.com:2222/owner/project.git",
            "file:///srv/git/project.git",
            "/srv/git/project.git",
            "/Users/someone/project/.git",
            "../project.git",
            "  https://example.com/owner/project.git\n"
        ]
        for form in forms {
            #expect(CloneSheet.suggestedName(for: form) == "project", "\(form)")
        }
        #expect(CloneSheet.suggestedName(for: "https://example.com/owner/my.project.git") == "my.project")
    }

    /// A scheme or a host alone names no repository, so the Name stays
    /// empty rather than read "https" or "example.com".
    @Test func hasNoNameUntilTheAddressHasAPath() {
        let starts = [
            "", "h", "https", "https:", "https:/", "https://", "https://example.com", "https://example.com/",
            "git@example.com", "git@example.com:", "ssh://git@example.com:2222", "..", "../", "/"
        ]
        for start in starts {
            #expect(CloneSheet.suggestedName(for: start).isEmpty, "\(start)")
        }
    }

    @Test func followsEachSuggestionUntilEdited() {
        var name = SuggestedText()
        name.suggest("pro")
        name.suggest("project")
        #expect(name.text == "project")
        #expect(!name.isEdited)

        name.edit("mine")
        #expect(name.isEdited)
        name.suggest("other")
        #expect(name.text == "mine")
    }

    /// A text field reports the text it already shows when the focus enters
    /// or leaves it. That is not the user's edit, and the name keeps following.
    @Test func aFieldReportingItsOwnTextIsNotAnEdit() {
        var name = SuggestedText()
        name.edit("")
        name.suggest("project")
        name.edit("project")
        #expect(!name.isEdited)
        name.suggest("project-two")
        #expect(name.text == "project-two")
    }

    /// Emptying the field is an edit like any other: the name stays empty.
    @Test func clearingTheNameIsAnEdit() {
        var name = SuggestedText()
        name.suggest("project")
        name.edit("")
        name.suggest("other")
        #expect(name.text.isEmpty)
    }
}
