import Foundation

/// A value kept in one of the app's cache files between launches: what a
/// list last showed, so that it opens whole and is only then read again.
/// Losing it costs a moment's reading, so nothing is said when the file
/// cannot be read or written.
struct CachedFile<Value: Codable & Sendable>: Sendable {
    var url: URL

    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    func save(_ value: Value) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            // Still right for this run; only not kept for the next.
        }
    }
}

/// What the list of repositories knew of each repository when it was last
/// read, kept between launches.
struct SavedReviews: Codable, Sendable {
    /// Raised when a review is saved differently: an older file is then
    /// left unread, and the repositories are simply read.
    static let currentVersion = 1

    var version = SavedReviews.currentVersion
    var reviews: [RepositoryReview]
    /// The repositories whose folders were gone.
    var missing: [UUID]

    static let standard = CachedFile<SavedReviews>(url: .cachesDirectory.appending(path: "Wye/Reviews.json"))
}
