import Foundation

/// A named group in the repository list.
struct RepositoryGroup: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
}

/// The repository list as saved. The first versions saved only the array of
/// repositories, which still reads: as the repositories, with no groups.
struct LibraryFile: Codable, Equatable {
    var version = 2
    var repositories: [RepositoryBookmark]
    var groups: [RepositoryGroup]
    /// Added later than the rest, so missing from older saved lists.
    var folders: [WatchedFolder]
    /// Added later still.
    var cloneLocation: CloneLocation?

    init(
        repositories: [RepositoryBookmark], groups: [RepositoryGroup], folders: [WatchedFolder] = [],
        cloneLocation: CloneLocation? = nil
    ) {
        self.repositories = repositories
        self.groups = groups
        self.folders = folders
        self.cloneLocation = cloneLocation
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 2
        repositories = try container.decode([RepositoryBookmark].self, forKey: .repositories)
        groups = try container.decodeIfPresent([RepositoryGroup].self, forKey: .groups) ?? []
        folders = try container.decodeIfPresent([WatchedFolder].self, forKey: .folders) ?? []
        cloneLocation = try container.decodeIfPresent(CloneLocation.self, forKey: .cloneLocation)
    }

    static func decode(_ data: Data) throws -> LibraryFile {
        let decoder = JSONDecoder()
        if let repositories = try? decoder.decode([RepositoryBookmark].self, from: data) {
            return LibraryFile(repositories: repositories, groups: [])
        }
        return try decoder.decode(LibraryFile.self, from: data)
    }

    func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }
}

/// How the repository list orders the repositories within each group.
enum RepositoryListOrder: String, CaseIterable, Identifiable {
    case name
    case lastOpened

    var id: Self { self }

    var title: String {
        switch self {
        case .name: "Name"
        case .lastOpened: "Last Opened"
        }
    }

    func sorted(_ bookmarks: [RepositoryBookmark]) -> [RepositoryBookmark] {
        switch self {
        case .name:
            bookmarks.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .lastOpened:
            bookmarks.sorted { lhs, rhs in
                let left = lhs.lastOpened ?? .distantPast
                let right = rhs.lastOpened ?? .distantPast
                if left != right { return left > right }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }
}
