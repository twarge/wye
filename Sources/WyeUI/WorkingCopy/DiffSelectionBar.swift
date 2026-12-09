import GitKit
import SwiftUI

/// Over a working copy file's diff, beside the file list's Stage button:
/// how many of its lines are selected, and buttons that stage or unstage
/// them, or throw them away, across all of the file's hunks at once.
///
/// It stays while nothing is selected, saying how to select lines, so the
/// diff does not jump when a selection begins or ends.
struct DiffSelectionBar: View {
    /// The side with the selection, or the one lines would be selected on.
    var actions: DiffLineActions

    var body: some View {
        let selected = actions.selection.wrappedValue
        HStack(spacing: 8) {
            if selected.isEmpty {
                // The whole of it where there is room, as in a wide window.
                ViewThatFits(in: .horizontal) {
                    Self.hint.fixedSize()
                    Self.shortHint
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(.secondary)
            } else {
                Text("^[\(selected.count) line](inflect: true) selected")
                    .lineLimit(1)
                    .monospacedDigit()
                Button("Deselect", systemImage: "xmark.circle.fill") {
                    actions.selection.wrappedValue = []
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Deselect the lines")
            }
            Spacer(minLength: 8)
            if let discard = actions.discard {
                Button("Discard…") { discard(selected) }
                    .buttonStyle(.bordered)
                    .disabled(selected.isEmpty)
                    .help("Throw away the selected lines’ changes")
            }
            Button("\(actions.verb) Lines") { actions.apply(selected) }
                .buttonStyle(.bordered)
                .disabled(selected.isEmpty)
                .help("\(actions.verb) the selected lines, and leave the rest")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private static var hint: Text {
        #if os(macOS)
        Text("Click or drag over changed lines to select them")
        #else
        Text("Tap changed lines, or drag down their numbers, to select them")
        #endif
    }

    private static var shortHint: Text {
        #if os(macOS)
        Text("Click or drag over lines to select them")
        #else
        Text("Tap lines to select them")
        #endif
    }
}
