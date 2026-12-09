import GitKit
import SwiftUI

/// The mark on a commit whose checks ran: how they stand over every
/// hosting service that ran any. A click shows each of them.
struct CommitCheckMark: View {
    var commit: OID
    var status: CheckStatus
    /// How large the mark is beside the row's text.
    var scale: Image.Scale = .medium

    @Environment(CommitCheckStore.self) private var store: CommitCheckStore?
    @State private var isShown = false

    var body: some View {
        Button {
            isShown.toggle()
        } label: {
            Image(systemName: status.symbol)
                .foregroundStyle(status.color)
                .imageScale(scale)
                .contentShape(.rect)
        }
        // Borderless, so that in a row only the mark takes the click.
        .buttonStyle(.borderless)
        .accessibilityLabel(status.summary)
        .popover(isPresented: $isShown) {
            if let store {
                CommitChecksPopover(store: store, commit: commit)
            }
        }
    }
}

/// Every check of a commit, under the repository and the workflow or stage
/// it ran in, each with buttons to copy the link to its page and open it.
struct CommitChecksPopover: View {
    var store: CommitCheckStore
    var commit: OID

    var body: some View {
        let sections = store.sections(for: commit)
        let runs = sections.flatMap { $0.entry.runs ?? [] }
        let isListed = sections.contains { $0.entry.runs != nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let status = store.statuses[commit] {
                    Image(systemName: status.symbol)
                        .foregroundStyle(status.color)
                }
                Text(isListed ? runs.tally(overall: store.statuses[commit]) : store.statuses[commit]?.summary ?? "No checks")
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(commit.abbreviated())
                    .font(.smallCode)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        if section.id != sections.first?.id {
                            Divider()
                                .padding(.vertical, 6)
                        }
                        CheckSectionRows(section: section, commit: commit)
                    }
                    if let failure = store.runFailures[commit] {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // As tall as its rows, until there are too many to show at once.
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 6) {
                if store.loadingRuns.contains(commit) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Reading…")
                } else if let listed = sections.compactMap(\.entry.runsFetchedAt).min() {
                    Text(listed.timeIntervalSinceNow > -60 ? "Read just now" : "Read \(listed.formatted(.relative(presentation: .named)))")
                }
                Spacer()
                Button("Read Again", systemImage: "arrow.clockwise") {
                    Task { await store.loadRuns(for: commit) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(store.loadingRuns.contains(commit))
                .help("Read the checks again")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .frame(width: 360)
        // A popover on an iPhone too, not a sheet over the history.
        .presentationCompactAdaptation(.popover)
        .task { await store.loadRuns(for: commit) }
    }
}

/// One repository's checks of a commit: the repository, then its checks
/// under their workflows or stages.
private struct CheckSectionRows: View {
    var section: CommitCheckStore.Section
    var commit: OID

    var body: some View {
        let source = section.source
        Text("\(source.path.fullPath) on \(source.kind.shortTitle)")
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        if let runs = section.entry.runs {
            let groups = runs.grouped
            ForEach(groups) { group in
                // Checks with no workflow or stage are not the last one's.
                if let title = group.title ?? (groups.count > 1 ? "Other" : nil) {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                        .padding(.bottom, 2)
                }
                ForEach(group.runs) { run in
                    CheckRunRow(run: run)
                }
            }
        } else if let status = section.entry.status {
            // Until its checks are listed, how they stand overall.
            Text(status.summary)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
        }
    }
}

/// One check: how it went, its name, how long it took or what became of
/// it, and buttons to copy the link to its page and to open it.
private struct CheckRunRow: View {
    var run: CheckRun

    @Environment(\.openURL) private var openURL
    /// Whether the link was just copied, which its button says for a moment.
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: run.status.symbol)
                .foregroundStyle(run.status.color)
                .imageScale(.small)
                .accessibilityLabel(run.status.summary)
            Text(run.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if let note {
                // Whole where it is a word or a time; a service's own
                // description gives way to the name.
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .trailing)
                    .fixedSize()
                    .layoutPriority(1)
            }
            linkButtons
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Copy the link and open it. A check with no page keeps their room,
    /// so that the notes beside them line up.
    private var linkButtons: some View {
        HStack(spacing: 2) {
            Button(isCopied ? "Copied" : "Copy Link", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                guard let url = run.url else { return }
                Platform.copyToClipboard(url.absoluteString)
                isCopied = true
            }
            .frame(width: 18)
            .help("Copy the link to this check")
            Button("Open", systemImage: "arrow.up.forward.square") {
                if let url = run.url { openURL(url) }
            }
            .frame(width: 18)
            .help(run.url.map { "Open on \($0.host() ?? "its page")" } ?? "")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .opacity(run.url == nil ? 0 : 1)
        .disabled(run.url == nil)
        .accessibilityHidden(run.url == nil)
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }

    /// What became of it where the mark does not say, else how long it took.
    private var note: String? {
        if let detail = run.detail { return detail }
        guard let duration = run.duration else { return nil }
        return Duration.seconds(duration.rounded())
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
    }
}
