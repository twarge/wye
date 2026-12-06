import SwiftUI

/// The frame of a sheet with a title.
///
/// On iOS and visionOS it is a navigation stack, whose bar shows the title
/// and the toolbar's Cancel and confirming buttons. A Mac sheet has no bar:
/// in a navigation stack it gets an iOS-style one, its title set in past the
/// room for a back button and out of line with everything under it, and
/// buttons placed as primary actions do not show at all. So on macOS the
/// title is part of the content, above it at the sheet's leading edge as in
/// the Mac's own dialogs, and the toolbar's Cancel and confirming buttons
/// sit at the bottom.
struct SheetStack<Content: View>: View {
    enum Placement {
        /// Above a form styled with `sheetFormStyle()`, at its margin.
        case form
        /// Above the content, set in by `inset` to line up with its text.
        case above(inset: CGFloat)
    }

    var title: Text
    var subtitle: String?
    var placement: Placement
    @ViewBuilder var content: Content

    /// A title written out, looked up in the string catalog.
    init(_ title: LocalizedStringKey, subtitle: String? = nil, placement: Placement = .form,
         @ViewBuilder content: () -> Content) {
        self.title = Text(title)
        self.subtitle = subtitle
        self.placement = placement
        self.content = content()
    }

    /// A title made elsewhere, shown as it is.
    @_disfavoredOverload
    init(_ title: some StringProtocol, subtitle: String? = nil, placement: Placement = .form,
         @ViewBuilder content: () -> Content) {
        self.title = Text(title)
        self.subtitle = subtitle
        self.placement = placement
        self.content = content()
    }

    #if os(macOS)
    private var inset: CGFloat {
        if case .above(let inset) = placement { inset } else { 20 }
    }
    #endif

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            SheetHeading(title: SheetTitle(title: title, subtitle: subtitle))
                .padding(.horizontal, inset)
                .padding(.top, 20)
                .padding(.bottom, 10)
            content
        }
        // Under the title, where a sheet is taller than what it holds.
        .frame(maxHeight: .infinity, alignment: .top)
        #else
        NavigationStack {
            if let subtitle {
                content
                    .navigationTitle(title)
                    .navigationSubtitle(subtitle)
            } else {
                content
                    .navigationTitle(title)
            }
        }
        #endif
    }
}

private struct SheetTitle: Equatable {
    var title: Text
    var subtitle: String?
}

private struct SheetHeading: View {
    var title: SheetTitle

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.title
                .font(.headline)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            if let subtitle = title.subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: A dialog's form

extension View {
    /// The form of a sheet. On macOS it is laid out as the Mac's own dialogs
    /// are: each label before its control, ending in a colon, the labels
    /// lined up on their colons, and checkboxes under the controls. On iOS
    /// it is a grouped form.
    func sheetFormStyle() -> some View {
        #if os(macOS)
        formStyle(.columns)
            .toggleStyle(SheetCheckboxStyle())
            .labeledContentStyle(ColonLabeledContentStyle())
            .environment(\.isDialogForm, true)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 16)
        #else
        formStyle(.grouped)
        #endif
    }


    /// A text view of several lines in a sheet's form. A Mac dialog's form
    /// draws nothing around it, so there it is dressed as a bordered text
    /// field; a grouped form's row is its frame on iOS.
    func sheetTextEditorStyle() -> some View {
        #if os(macOS)
        scrollContentBackground(.hidden)
            .padding(Platform.textEditorFieldPadding)
            .background(.background, in: .rect(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(.separator)
            }
        #else
        self
        #endif
    }
}

/// A section of a sheet's form with a note about it. In a grouped form the
/// note is the section's footer. A Mac dialog's form, as `sheetFormStyle()`
/// lays it out, gives a footer no place of its own (it runs past the form's
/// edge), so there the note is the section's last row, under the controls
/// it explains, smaller and quieter than they are.
struct SheetSection<Content: View, Header: View, Note: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var header: Header
    @ViewBuilder var note: Note

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder note: () -> Note) {
        self.content = content()
        self.header = header()
        self.note = note()
    }

    #if os(macOS)
    @Environment(\.isDialogForm) private var isDialogForm
    #endif

    var body: some View {
        #if os(macOS)
        if isDialogForm {
            dialogSection
        } else {
            groupedSection
        }
        #else
        groupedSection
        #endif
    }

    #if os(macOS)
    private var dialogSection: some View {
        Section {
            content
            note
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 6)
        } header: {
            header
        }
    }
    #endif

    private var groupedSection: some View {
        Section {
            content
        } header: {
            header
        } footer: {
            note
        }
    }
}

#if os(macOS)
extension EnvironmentValues {
    /// Whether the form around is laid out as a Mac dialog's, by
    /// `sheetFormStyle()`, rather than in grouped sections.
    @Entry fileprivate var isDialogForm = false
}
#endif

extension SheetSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder note: () -> Note) {
        self.init(content: content, header: { EmptyView() }, note: note)
    }
}

extension SheetSection where Header == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content, @ViewBuilder note: () -> Note) {
        self.init(content: content, header: { Text(title) }, note: note)
    }

    @_disfavoredOverload
    init(_ title: some StringProtocol, @ViewBuilder content: () -> Content, @ViewBuilder note: () -> Note) {
        self.init(content: content, header: { Text(title) }, note: note)
    }
}

#if os(macOS)
/// Labels beside their controls end in a colon in a Mac dialog.
private struct ColonLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            configuration.content
        } label: {
            HStack(spacing: 0) {
                configuration.label
                Text(verbatim: ":")
            }
        }
        .labeledContentStyle(.automatic)
    }
}

/// A checkbox before its title, which takes no colon.
private struct SheetCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.checkbox)
            .labeledContentStyle(.automatic)
    }
}
#endif
