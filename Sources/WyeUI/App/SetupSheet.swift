import GitKit
import SwiftUI

/// What Wye needs before it is of much use, and asks for when the app
/// opens without it: who commits are by, and on macOS where clones go.
@MainActor
enum Setup {
    /// Whether this run of the app has asked. Once is enough: Not Now
    /// holds until the app is opened again.
    static var hasAsked = false

    /// Whether there is something to ask for: no identity with both a name
    /// and an email, or no folder for clones where one is picked.
    static func isNeeded(profile: AuthorProfile?, cloneFolder: URL?, picksCloneFolder: Bool) -> Bool {
        !(profile?.isComplete ?? false) || (picksCloneFolder && cloneFolder == nil)
    }

    static var isNeeded: Bool {
        isNeeded(
            profile: AuthorProfiles.shared.defaultProfile,
            cloneFolder: RepositoryLibrary.shared.defaultCloneFolder,
            picksCloneFolder: Platform.clonesIntoChosenFolder
        )
    }

    /// The name the sheet starts with when none is set: the one on the
    /// user's account on the Mac.
    static var suggestedName: String {
        #if os(macOS)
        NSFullUserName()
        #else
        ""
        #endif
    }
}

extension View {
    /// Asks for the name, email and clone folder in the first window to
    /// open, when one of them is not set.
    func asksForSetup() -> some View {
        // On a view of its own: one view takes one sheet of each kind.
        background { SetupPresenter() }
    }
}

private struct SetupPresenter: View {
    @State private var isPresented = false

    var body: some View {
        Color.clear
            .task {
                guard !Setup.hasAsked else { return }
                Setup.hasAsked = true
                isPresented = Setup.isNeeded
            }
            .sheet(isPresented: $isPresented) { SetupSheet() }
    }
}

/// Asks for the full name and email commits are made as and, on macOS, the
/// folder clones and new repositories go into. Each starts as it is set.
struct SetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile = AuthorProfiles.shared.defaultProfile
        ?? AuthorProfile(name: Setup.suggestedName, email: "")
    @State private var error: Notice?

    var body: some View {
        SheetStack("Welcome to Wye") {
            Form {
                SheetTitleSection()
                Section {
                    TextField("Full Name", text: $profile.name)
                        .textContentType(.name)
                    TextField("Email", text: $profile.email)
                        .textContentType(.emailAddress)
                        .autocorrectionDisabled()
                        .noAutocapitalization()
                    NoticeRow(notice: $error)
                } footer: {
                    Text("Your commits are made as this name and email. More identities can be added in Settings.")
                }
                if Platform.clonesIntoChosenFolder {
                    Section {
                        CloneLocationSettingsRow()
                    } footer: {
                        Text("The folder repositories you clone or create go into, unless you choose another.")
                    }
                }
            }
            .groupedFormStyle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not Now", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!profile.isComplete)
                }
            }
        }
        .sheetMinimumSize(width: 440, height: 340)
        .onAppear {
            if profile.name.isEmpty { profile.name = Setup.suggestedName }
        }
    }

    private func save() {
        profile.name = profile.name.trimmingCharacters(in: .whitespaces)
        profile.email = profile.email.trimmingCharacters(in: .whitespaces)
        do {
            try AuthorProfiles.shared.save(profile)
            dismiss()
        } catch {
            self.error = Notice(error)
        }
    }
}
