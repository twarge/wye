import Foundation
import SwiftUI

/// The folder the clone and new repository sheets start with, as set in
/// Settings. With none set it is the first watched folder.
enum CloneLocation: Codable, Hashable {
    /// One of the watched folders.
    case watched(UUID)
    /// A folder the user picked, as bookmark data that carries the
    /// permission to open it again.
    case folder(Data)
}

/// A folder the clone and new repository sheets offer.
struct CloneFolder: Identifiable, Hashable {
    var url: URL
    var id: String { url.standardizedFileURL.path(percentEncoded: false) }

    /// The folder's path, with the home folder as `~`.
    var path: String {
        let path = url.path(percentEncoded: false)
        let home = URL.homeDirectory.path(percentEncoded: false)
        return path.hasPrefix(home) ? "~/" + path.dropFirst(home.count) : path
    }

    func isAt(_ other: URL?) -> Bool {
        other.map { CloneFolder(url: $0).id == id } ?? false
    }
}

extension RepositoryLibrary {
    /// The folder a clone goes into unless another is chosen for it: the
    /// one set in Settings, otherwise the first watched folder. `nil` when
    /// there is neither, or neither can be reached.
    var defaultCloneFolder: URL? {
        cloneLocation.flatMap(url(of:)) ?? watchedCloneFolders.first?.url
    }

    /// The folders to offer for a clone: the watched folders, and the one
    /// picked in Settings.
    var cloneFolders: [CloneFolder] {
        var folders = watchedCloneFolders
        if let chosen = chosenCloneFolder, !folders.contains(where: { $0.id == chosen.id }) {
            folders.append(chosen)
        }
        return folders
    }

    /// The folder picked in Settings, when there is one and it can be reached.
    var chosenCloneFolder: CloneFolder? {
        guard case .folder = cloneLocation, let url = cloneLocation.flatMap(url(of:)) else { return nil }
        return CloneFolder(url: url)
    }

    /// Sets where clones go; `nil` for the first watched folder.
    func setCloneLocation(_ location: CloneLocation?) {
        cloneLocation = location
        sortAndSave()
    }

    /// Sets where clones go to a folder the user picked.
    func setCloneFolder(_ url: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isScoped { url.stopAccessingSecurityScopedResource() }
        }
        // A watched folder is kept as that, so the two stay one entry.
        let picked = CloneFolder(url: url)
        if let watched = folders.first(where: { folder in openFolders[folder.id].map { picked.isAt($0.url) } ?? false }) {
            setCloneLocation(.watched(watched.id))
        } else {
            setCloneLocation(.folder(try url.repositoryBookmark()))
        }
    }

    private var watchedCloneFolders: [CloneFolder] {
        folders.compactMap { openFolders[$0.id].map { CloneFolder(url: $0.url) } }
    }

    private func url(of location: CloneLocation) -> URL? {
        switch location {
        case .watched(let id):
            return openFolders[id]?.url
        case .folder(let data):
            var isStale = false
            return try? URL(resolvingRepositoryBookmark: data, isStale: &isStale)
        }
    }
}

/// The Location row of the clone and new repository sheets on macOS: the
/// folder the repository goes into, starting with the default, with the
/// watched folders and the one from Settings to pick from.
struct CloneLocationRow: View {
    @Binding var parent: URL?
    var failed: (any Error) -> Void

    @Environment(RepositoryLibrary.self) private var library
    @State private var isChoosingFolder = false

    var body: some View {
        LabeledContent("Location") {
            let folders = library.cloneFolders
            if folders.isEmpty {
                HStack {
                    Text(parent?.lastPathComponent ?? "None")
                        .foregroundStyle(parent == nil ? .secondary : .primary)
                    Button("Choose…") { isChoosingFolder = true }
                }
            } else {
                Menu(parent?.lastPathComponent ?? "None") {
                    ForEach(folders) { folder in
                        Toggle(folder.path, isOn: Binding { folder.isAt(parent) } set: { if $0 { parent = folder.url } })
                    }
                    // One picked for this sheet alone.
                    if let parent, !folders.contains(where: { $0.isAt(parent) }) {
                        Toggle(CloneFolder(url: parent).path, isOn: .constant(true))
                    }
                    Divider()
                    Button("Choose…") { isChoosingFolder = true }
                }
                .fixedSize()
            }
        }
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): parent = url
            case .failure(let failure): failed(failure)
            }
        }
        .onAppear {
            if parent == nil { parent = library.defaultCloneFolder }
        }
    }
}

/// The row in Settings that says where clones and new repositories go.
struct CloneLocationSettingsRow: View {
    @State private var library = RepositoryLibrary.shared
    @State private var isChoosingFolder = false
    @State private var error: Notice?

    var body: some View {
        LabeledContent("Clone Into") {
            Menu(library.defaultCloneFolder?.lastPathComponent ?? "None") {
                Toggle(
                    library.folders.isEmpty ? "Ask Each Time" : "First Watched Folder",
                    isOn: Binding { library.cloneLocation == nil } set: { if $0 { library.setCloneLocation(nil) } }
                )
                Section {
                    ForEach(library.folders) { folder in
                        Toggle(library.path(of: folder) ?? folder.name, isOn: Binding {
                            library.cloneLocation == .watched(folder.id)
                        } set: {
                            if $0 { library.setCloneLocation(.watched(folder.id)) }
                        })
                    }
                    if let chosen = library.chosenCloneFolder {
                        Toggle(chosen.path, isOn: .constant(true))
                    }
                }
                Section {
                    Button("Choose…") { isChoosingFolder = true }
                }
            }
            .fixedSize()
            // On the menu, not the row: a form lines a row's label up with
            // the others only when the row itself is what it is given.
            .help("The folder the Clone and New Repository sheets start with")
            .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
                do {
                    try library.setCloneFolder(try result.get())
                } catch {
                    self.error = Notice(error)
                }
            }
            .notice(for: $error)
        }
    }
}
