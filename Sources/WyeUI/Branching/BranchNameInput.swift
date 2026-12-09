import SwiftUI

/// What a field for a branch's name keeps of what is typed or pasted into
/// it: git allows no spaces in a branch's name, so each becomes a hyphen as
/// it is typed. Spaces before the name are dropped instead, since a name
/// cannot start with a hyphen.
enum BranchNameInput {
    static func normalized(_ text: String) -> String {
        String(text.drop(while: \.isWhitespace).map { $0.isWhitespace ? "-" : $0 })
    }
}

extension View {
    /// Turns each space typed into a branch's name into a hyphen.
    func branchNameInput(_ text: Binding<String>) -> some View {
        onChange(of: text.wrappedValue) { _, typed in
            let normalized = BranchNameInput.normalized(typed)
            if normalized != typed { text.wrappedValue = normalized }
        }
    }
}
