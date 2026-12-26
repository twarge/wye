import Foundation

/// Folders handed to a window that hold no repository, for it to ask
/// whether to create one in each: picked with Add Repository, dropped on
/// the list, or opened with Wye from the Finder.
struct NewRepositoryOffer: Hashable {
    var folders: [URL]
    /// Whether the repository is opened once it is there, as one added
    /// would have been: when its folder was the only thing handed over.
    var opens = true
    /// The group of the list the folders were dropped on, for the
    /// repositories to go in.
    var group: RepositoryGroup.ID?

    /// As many folders as the question names; more are counted.
    static let mostNamed = 3

    var title: String {
        folders.count == 1
            ? "Create a Repository in \(names[0])?"
            : "Create Repositories in \(folders.count.formatted()) Folders?"
    }

    /// What the folders are, what creating does to them, and what to do
    /// instead about the likeliest mistake: a folder inside a repository,
    /// or the one around it.
    var message: String {
        if folders.count == 1 {
            return "\(names[0]) is not a git repository. Creating one there leaves its files as they are, for "
                + "you to commit. If it is part of a repository, add the folder that contains the .git folder "
                + "instead."
        }
        let subject = folders.count <= Self.mostNamed
            ? names.formatted(.list(type: .and)) : "\(folders.count.formatted()) folders"
        return "\(subject) are not git repositories. Creating one in each leaves their files as they are, for "
            + "you to commit. If a folder is part of a repository, add the folder that contains the .git "
            + "folder instead."
    }

    var button: String {
        folders.count == 1 ? "Create Repository" : "Create Repositories"
    }

    private var names: [String] {
        folders.map { "“\($0.lastPathComponent)”" }
    }
}
