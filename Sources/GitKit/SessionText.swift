import Foundation

/// The lines a network operation writes in its transcript
/// (``Transfer/sessionLines``): pure, so the wording can be tested.
public enum SessionText {
    static func fetch(remote: String, url: String?, prune: Bool) -> String {
        "Fetch from \(named(remote, url: url))" + (prune ? ", removing branches deleted there" : "")
    }

    /// What a push sends where, a line for each branch. Tags are counted,
    /// since a push can take hundreds along.
    static func push(_ refspecs: [String], remote: String, url: String?) -> [String] {
        var lines = ["Push to \(named(remote, url: url))"]
        var tags = 0
        for refspec in refspecs {
            let isForced = refspec.hasPrefix("+")
            let parts = refspec.drop { $0 == "+" }.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                lines.append("  \(refspec)")
                continue
            }
            let (source, destination) = (String(parts[0]), String(parts[1]))
            if source.isEmpty {
                lines.append("  delete \(destination)")
            } else if source.hasPrefix("refs/tags/"), source == destination, refspecs.count > 4 {
                tags += 1
            } else {
                lines.append("  \(source) → \(destination)" + (isForced ? " (forced, if the remote has not moved)" : ""))
            }
        }
        if tags > 0 {
            lines.append("  and \(tags) \(tags == 1 ? "tag" : "tags")")
        }
        return lines
    }

    static func ssh(host: String, username: String, keys: Int) -> String {
        "SSH to \(host) as \(username), offering \(keys) \(keys == 1 ? "key" : "keys")"
    }

    private static func named(_ remote: String, url: String?) -> String {
        guard let url, !url.isEmpty else { return remote }
        return "\(remote) (\(withoutPassword(url)))"
    }

    /// A URL as it can be shown. Over HTTP whatever stands before the
    /// host is left out: a password, or a token given as the name, as the
    /// hosting services take it. Elsewhere the name stays and a password goes.
    public static func withoutPassword(_ url: String) -> String {
        guard let scheme = url.range(of: "://") else { return url }
        let rest = url[scheme.upperBound...]
        let authority = rest.prefix { $0 != "/" }
        guard let at = authority.lastIndex(of: "@") else { return url }
        let name = authority[..<at].prefix { $0 != ":" }
        let isWeb = url.lowercased().hasPrefix("http")
        return url[..<scheme.upperBound] + (isWeb || name.isEmpty ? "" : name + "@") + rest[rest.index(after: at)...]
    }
}

extension TransferProgress.Phase {
    /// The phase as a line of the transcript.
    var sessionNote: String {
        switch self {
        case .connecting: "Connecting"
        case .receivingObjects: "Receiving objects"
        case .resolvingDeltas: "Resolving deltas"
        case .countingObjects: "Counting objects"
        case .sendingObjects: "Sending objects"
        case .checkingOut: "Checking out files"
        }
    }
}
