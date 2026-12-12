import GitKit
import SwiftUI

/// Lists, adds and removes the rules in `.gitignore`, in this clone's own
/// exclude file, and in the app's global ignore file.
struct IgnoreRulesSheet: View {
    var model: RepositoryModel
    /// A rule to start the new one from, and where it goes.
    var initial: CustomIgnoreRequest?

    @Environment(\.dismiss) private var dismiss
    @State private var file = IgnoreFile.shared
    @State private var patterns: [String] = []
    @State private var newPattern = ""
    /// Tracked files a new rule matches, offered to stop tracking.
    @State private var nowIgnoredTracked: [String] = []

    var body: some View {
        SheetStack("Ignore Rules") {
            Form {
                SheetSection {
                    Picker("Rules In", selection: $file) {
                        Text(".gitignore").tag(IgnoreFile.shared)
                        Text("This Clone Only").tag(IgnoreFile.local)
                        Text("Every Repository").tag(IgnoreFile.global)
                    }
                    .pickerStyle(.segmented)
                } note: {
                    switch file {
                    case .shared:
                        Text("The .gitignore at the top of the repository. Committing it shares the rules with everyone.")
                    case .local:
                        Text("Kept in .git/info/exclude, which is never committed.")
                    case .global:
                        Text(GlobalIgnoreRulesSheet.explanation)
                    }
                }

                IgnoreRuleSections(
                    patterns: patterns, newPattern: $newPattern,
                    add: { Task { await add() } }, remove: { removed in Task { await remove(removed) } }
                )
            }
            .groupedFormStyle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheetMinimumSize(width: 460, height: 480)
        .task(id: file) {
            await load()
        }
        .onAppear {
            if let initial {
                file = initial.file
                newPattern = initial.pattern
            }
        }
        .confirmationDialog(
            "Stop Tracking the \(nowIgnoredTracked.count.formatted()) Tracked Files the Rule Matches?",
            isPresented: Binding { !nowIgnoredTracked.isEmpty } set: { if !$0 { nowIgnoredTracked = [] } },
            titleVisibility: .visible
        ) {
            Button("Stop Tracking", role: .destructive) {
                let paths = nowIgnoredTracked
                Task { await model.stopTracking(paths) }
            }
        } message: {
            Text("git keeps showing changes to tracked files, even ignored ones. They stay on disk as they are, but leave the index: the next commit removes them from the repository, and from other working copies when they pull it.")
        }
    }

    private func load() async {
        do {
            patterns = try await model.repository.ignorePatterns(in: file)
        } catch {
            model.report(error)
        }
    }

    private func add() async {
        let pattern = newPattern.trimmingCharacters(in: .whitespaces)
        guard !pattern.isEmpty else { return }
        nowIgnoredTracked = await model.ignore(pattern, in: file, offeringToStopTracking: false)
        newPattern = ""
        await load()
    }

    private func remove(_ removed: [String]) async {
        let file = file
        await model.perform { try await $0.removeIgnorePatterns(Set(removed), from: file) }
        await load()
    }
}

/// The rules of an ignore file, each with a button to remove it, and a
/// field to add one: the sections the ignore sheets share.
struct IgnoreRuleSections: View {
    var patterns: [String]
    @Binding var newPattern: String
    /// What the field's example and the note under it speak of: a rule
    /// for one repository can be anchored to its top.
    var isGlobal = false
    var add: () -> Void
    var remove: ([String]) -> Void

    var body: some View {
        Section("Rules") {
            if patterns.isEmpty {
                Text("No rules yet")
                    .foregroundStyle(.secondary)
            }
            ForEach(patterns, id: \.self) { pattern in
                HStack {
                    Text(pattern)
                        .font(.code)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Remove", systemImage: "minus.circle", role: .destructive) {
                        remove([pattern])
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Remove this rule")
                }
            }
            .onDelete { offsets in
                remove(offsets.map { patterns[$0] })
            }
        }

        SheetSection {
            HStack {
                // The example is the field's help text, grey and gone once
                // something is typed. As the field's title, a Mac's grouped
                // form set it before the field as a label, dark and over
                // two lines, and what was typed against the far edge.
                TextField(
                    "Pattern", text: $newPattern,
                    prompt: isGlobal ? Text("Pattern, such as *.swp or .idea/") : Text("Pattern, such as *.log or /build/")
                )
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .font(.code)
                    .autocorrectionDisabled()
                    .noAutocapitalization()
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Add a Rule")
        } note: {
            Text("A leading / anchors a rule to the top of the repository, a trailing / matches only folders, and * matches anything but /.")
        }
    }
}

/// Lists, adds and removes the rules of the app's global ignore file,
/// from Settings, where no repository is at hand.
struct GlobalIgnoreRulesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var patterns: [String] = []
    @State private var newPattern = ""
    @State private var failure: String?

    /// What the list is, wherever it is shown.
    static let explanation: LocalizedStringKey =
        "Wye’s own list, for every repository it opens. git on the command line keeps its own and does not read this one."

    var body: some View {
        SheetStack("Ignored in Every Repository") {
            Form {
                Section {
                    Text(Self.explanation)
                        .foregroundStyle(.secondary)
                    if let failure {
                        Text(failure)
                            .foregroundStyle(.red)
                    }
                }
                IgnoreRuleSections(
                    patterns: patterns, newPattern: $newPattern, isGlobal: true,
                    add: {
                        let pattern = newPattern.trimmingCharacters(in: .whitespaces)
                        guard !pattern.isEmpty else { return }
                        change { try GitEnvironment.addGlobalIgnorePatterns([pattern]) }
                        newPattern = ""
                    },
                    remove: { removed in
                        change { try GitEnvironment.removeGlobalIgnorePatterns(Set(removed)) }
                    }
                )
            }
            .groupedFormStyle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheetMinimumSize(width: 460, height: 440)
        .onAppear { load() }
    }

    private func load() {
        patterns = (try? GitEnvironment.globalIgnorePatterns()) ?? []
    }

    /// Changes the file, then has the open repositories read their
    /// changes again: what they list as untracked follows the rules.
    private func change(_ body: () throws -> Void) {
        do {
            try body()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        load()
        for model in OpenRepositories.all {
            Task { await model.refresh() }
        }
    }
}

/// A rule to write in an ignore file, for the rules sheet to start from.
struct CustomIgnoreRequest: Identifiable, Hashable {
    var pattern: String
    var file: IgnoreFile

    var id: Self { self }
}

extension EnvironmentValues {
    /// Opens the ignore rules with a rule to edit before adding it, from a
    /// file's context menu.
    @Entry var requestCustomIgnore = RequestCustomIgnoreAction { _ in }
}

/// What `requestCustomIgnore` calls: a struct, so the environment does not
/// hold a bare closure, which it cannot compare.
struct RequestCustomIgnoreAction {
    var handler: @MainActor (CustomIgnoreRequest) -> Void

    @MainActor func callAsFunction(_ request: CustomIgnoreRequest) {
        handler(request)
    }
}
