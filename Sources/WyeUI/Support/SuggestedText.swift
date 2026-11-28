import Foundation

/// A text field's text that follows a suggestion until the user types their
/// own: a clone's folder name, which follows its address.
struct SuggestedText: Equatable {
    private(set) var text = ""
    /// Whether the user typed their own, which suggestions then leave alone.
    private(set) var isEdited = false

    /// Takes a new suggestion, unless the user has typed their own.
    mutating func suggest(_ suggestion: String) {
        if !isEdited { text = suggestion }
    }

    /// Takes what the text field reports. A field also reports the text it
    /// already shows, when the focus enters or leaves it, so only a change
    /// is the user's edit.
    mutating func edit(_ typed: String) {
        guard typed != text else { return }
        text = typed
        isEdited = true
    }
}
