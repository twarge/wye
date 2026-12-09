import Testing
@testable import WyeUI

/// A branch name field turns spaces into hyphens as they are typed.
@Suite struct BranchNameInputTests {
    @Test func spacesBecomeHyphens() {
        #expect(BranchNameInput.normalized("fix the login") == "fix-the-login")
        #expect(BranchNameInput.normalized("feature ") == "feature-")
        #expect(BranchNameInput.normalized("two  spaces") == "two--spaces")
        #expect(BranchNameInput.normalized("tab\there") == "tab-here")
    }

    @Test func leadingSpacesAreDropped() {
        #expect(BranchNameInput.normalized("  feature/x") == "feature/x")
        #expect(BranchNameInput.normalized(" ") == "")
    }

    @Test func aNameWithoutSpacesIsKept() {
        #expect(BranchNameInput.normalized("release/1.2") == "release/1.2")
        #expect(BranchNameInput.normalized("") == "")
    }
}
