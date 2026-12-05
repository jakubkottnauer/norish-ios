import Foundation

/// Turns what someone types ("norish.home.lan", "https://food.example.com/norish/") into the
/// server's root URL: a scheme (https unless they named one), no trailing slash, any base path kept.
nonisolated enum ServerAddress {
    static func normalize(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty
        else { return nil }
        return url
    }

    /// Whether a URL is on the server itself (same scheme, host and port): only there may the
    /// session cookie or API key go.
    static func isSameOrigin(_ url: URL, as server: URL) -> Bool {
        func port(_ url: URL) -> Int? { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : url.scheme?.lowercased() == "http" ? 80 : nil) }
        return url.scheme?.lowercased() == server.scheme?.lowercased()
            && url.host()?.lowercased() == server.host()?.lowercased()
            && port(url) == port(server)
    }

    /// Resolves a path the server returns (`/recipes/…/image.jpg`) against the server, base path included.
    static func resolve(_ path: String?, against server: URL) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if let absolute = URL(string: path), absolute.scheme != nil {
            return absolute
        }
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return server.appending(path: relative)
    }
}
