import SwiftUI

/// The Repositories section of Settings: the branch a new repository
/// starts on, the folder clones go into on macOS, when a branch counts as stale and when one is archived
/// without being asked, how many tags the sidebar lists, whether
/// submodules follow an operation that changes the commits recorded for
/// them, and the files ignored in every repository.
struct RepositorySettingsSection: View {
    @AppStorage(NewRepositoryPreferences.defaultBranchKey) private var defaultBranch = NewRepositoryPreferences.standardBranch
    @AppStorage(BranchPreferences.staleMonthsKey) private var staleMonths = 3
    @AppStorage(BranchPreferences.autoArchiveMonthsKey) private var autoArchiveMonths = 0
    @AppStorage(SidebarPreferences.tagLimitKey) private var tagLimit = SidebarPreferences.defaultTagLimit
    @AppStorage(SubmodulePreferences.autoUpdateKey) private var submoduleUpdates = SubmodulePreferences.always
    @State private var isEditingIgnoreRules = false

    var body: some View {
        Section("Repositories") {
            // Labeled apart from the field: on iOS a field's own title is
            // only its placeholder, and this one is never empty.
            LabeledContent("New Repositories Start On") {
                TextField("Branch", text: $defaultBranch, prompt: Text(NewRepositoryPreferences.standardBranch))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .noAutocapitalization()
                    .branchNameInput($defaultBranch)
            }
            if Platform.clonesIntoChosenFolder {
                CloneLocationSettingsRow()
            }
            Picker("Mark Branches as Stale After", selection: $staleMonths) {
                ForEach(BranchPreferences.staleChoices, id: \.self) { months in
                    Text(months == 0 ? "Never" : Self.months(months)).tag(months)
                }
            }
            Picker("Archive Branches After", selection: $autoArchiveMonths) {
                ForEach(BranchPreferences.autoArchiveChoices, id: \.self) { months in
                    Text(months == 0 ? "Never" : Self.months(months)).tag(months)
                }
            }
            Stepper(value: $tagLimit, in: SidebarPreferences.tagLimitRange) {
                LabeledContent("Tags in the Sidebar", value: SidebarPreferences.tagLimit(tagLimit).formatted())
            }
            Toggle("Update Submodules Automatically", isOn: Binding {
                submoduleUpdates != SubmodulePreferences.off
            } set: {
                submoduleUpdates = $0 ? SubmodulePreferences.always : SubmodulePreferences.off
            })
            LabeledContent("Ignored in Every Repository") {
                Button("Edit…") { isEditingIgnoreRules = true }
            }
        }
        .sheet(isPresented: $isEditingIgnoreRules) {
            GlobalIgnoreRulesSheet()
        }
    }

    private static func months(_ count: Int) -> String {
        count == 1 ? "1 Month" : "\(count) Months"
    }
}

enum NewRepositoryPreferences {
    static let defaultBranchKey = "newRepository.defaultBranch"
    static let standardBranch = "main"

    static var defaultBranch: String {
        let saved = UserDefaults.standard.string(forKey: defaultBranchKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return saved.isEmpty ? standardBranch : saved
    }
}
