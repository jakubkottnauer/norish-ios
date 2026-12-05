import Foundation

/// Norish's recipe import from a web page: `recipes.importFromUrl` queues it on the server, which
/// fetches and parses the page in the background; `recipes.importStatus` reports how it went.
struct RecipeImportAPI: Sendable {
    let client: TRPCClient

    struct Started: Decodable, Sendable {
        /// The recipe the import will create, or, when the page is already in the library, that recipe.
        let recipeId: String
        /// `queued`, or `exists` when the library already holds this page's recipe.
        let status: String

        var alreadyImported: Bool { status == "exists" }
    }

    struct Progress: Decodable, Sendable {
        /// `waiting`, `active`, `completed` or `failed`.
        let status: String
        let step: String?
        let error: String?

        var isSettled: Bool { status == "completed" || status == "failed" }
    }

    func start(url: String) async throws -> Started {
        struct Input: Encodable, Sendable { let url: String }
        return try await client.mutation("recipes.importFromUrl", input: Input(url: url))
    }

    /// Waits up to `wait` seconds on the server for the import to settle. It stays under the
    /// client's 30-second request timeout.
    func progress(of recipeId: String, wait: Int = 20) async throws -> Progress {
        struct Input: Encodable, Sendable { let recipeId: String; let wait: Int }
        return try await client.query("recipes.importStatus", input: Input(recipeId: recipeId, wait: min(wait, 25)))
    }

    /// The web page in something shared or pasted: a URL, or the first link in a piece of text.
    nonisolated static func webPage(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
           url.host() != nil {
            return url
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        return detector.matches(in: trimmed, range: range)
            .compactMap(\.url)
            .first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }
}
