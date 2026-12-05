import Foundation

/// Turns what someone types ("norish.home.lan", "https://food.example.com/norish/") into the
/// server's root URL: a scheme (https unless they named one), no trailing slash, any base path kept.
enum ServerAddress {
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
