import Foundation

/// An address the user typed for a server of their own, cleaned up.
nonisolated struct ServerAddress: Equatable {
    enum Problem: Error, Equatable {
        case empty
        case notHTTPS
        case invalid
    }

    /// Ends in a slash, so that what is appended goes inside the path the
    /// user gave and not beside its last part.
    let url: URL

    /// What the server answers under, beside the web app: `api/data`.
    func api(_ path: String) -> URL {
        url.appending(path: "api/" + path, directoryHint: .notDirectory)
    }

    /// As one would say it: `https://hippotrophy.example.com`.
    var text: String {
        let text = url.absoluteString
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }

    /// Without a scheme it is taken as HTTPS; with `http` it is refused,
    /// because the password would cross the network as it is.
    /// - Parameter allowsLoopback: whether `http` will do for a server on this
    ///   very device, or on the Mac a simulator runs on: what is sent there
    ///   crosses no network.
    static func parse(_ text: String, allowsLoopback: Bool = false) -> Result<ServerAddress, Problem> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard var parts = URLComponents(string: withScheme), let scheme = parts.scheme?.lowercased() else {
            return .failure(.invalid)
        }
        let isLoopback = allowsLoopback && scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(parts.host?.lowercased())
        guard scheme == "https" || isLoopback else { return .failure(.notHTTPS) }
        guard let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil
        else { return .failure(.invalid) }
        parts.scheme = scheme
        if !parts.path.hasSuffix("/") { parts.path += "/" }
        guard let url = parts.url else { return .failure(.invalid) }
        return .success(ServerAddress(url: url))
    }
}
