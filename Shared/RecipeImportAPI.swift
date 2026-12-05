import Foundation

/// Norish's recipe import from a web page: `recipes.importFromUrl` queues it on the server, which
/// fetches and parses the page in the background; `recipes.importStatus` reports how it went.
nonisolated struct RecipeImportAPI: Sendable {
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

    /// Queues pasted recipe text (plain text, JSON-LD or YAML). One paste can hold several recipes.
    func start(text: String) async throws -> [String] {
        struct Input: Encodable, Sendable { let text: String }
        struct Output: Decodable, Sendable { let recipeIds: [String] }
        return try await client.mutation("recipes.importFromPaste", input: Input(text: text), as: Output.self).recipeIds
    }

    /// Queues photos of a recipe (JPEG) for the server's AI to read. Answers the recipe's id.
    func start(photos: [Data]) async throws -> String {
        let files = photos.enumerated().map { index, data in
            TRPCClient.FilePart(field: "file\(index)", filename: "photo-\(index + 1).jpg", mimeType: "image/jpeg", data: data)
        }
        return try await client.upload("recipes.importFromImages", files: files, as: String.self)
    }

    /// The recipes whose imports are still queued or running on the server, of every kind.
    func pending() async throws -> Set<String> {
        struct Pending: Decodable, Sendable { let recipeId: String }
        return Set(try await client.query("recipes.getPending", as: [Pending].self).map(\.recipeId))
    }

    /// Whether a recipe exists yet; the photo and text imports have no status of their own.
    func exists(_ recipeId: String) async throws -> Bool {
        struct Input: Encodable, Sendable { let id: String }
        do {
            _ = try await client.query("recipes.get", input: Input(id: recipeId), as: Ignored.self)
            return true
        } catch APIError.server(let code, _, _) where code == "NOT_FOUND" {
            return false
        }
    }

    /// Whether the server has AI turned on, which reading photos needs.
    func aiEnabled() async throws -> Bool {
        struct Permissions: Decodable, Sendable { let isAIEnabled: Bool }
        return try await client.query("permissions.get", as: Permissions.self).isAIEnabled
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
