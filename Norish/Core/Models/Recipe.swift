import Foundation

/// A recipe as `recipes.list` returns it: enough for a card in the library.
nonisolated struct RecipeSummary: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let description: String?
    let servings: Int?
    let prepMinutes: Int?
    let cookMinutes: Int?
    let totalMinutes: Int?
    let image: String?
    let tags: [Tag]
    let averageRating: Double?
    let ratingCount: Int?
    let updatedAt: Date?

    var minutes: Int? { totalMinutes ?? Self.sum(prepMinutes, cookMinutes) }

    static func sum(_ a: Int?, _ b: Int?) -> Int? {
        switch (a, b) {
        case (nil, nil): nil
        default: (a ?? 0) + (b ?? 0)
        }
    }
}

/// One page of the library's recipes.
nonisolated struct RecipePage: Decodable, Sendable {
    let recipes: [RecipeSummary]
    let total: Int
    let nextCursor: Int?
}

nonisolated struct Tag: Decodable, Hashable, Sendable {
    let name: String
}

/// A recipe as `recipes.get` returns it.
nonisolated struct Recipe: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let description: String?
    let url: String?
    let servings: Int?
    let prepMinutes: Int?
    let cookMinutes: Int?
    let totalMinutes: Int?
    let notes: String?
    let systemUsed: MeasurementSystem?
    let calories: Int?
    let fat: String?
    let carbs: String?
    let protein: String?
    let recipeIngredients: [RecipeIngredient]
    let steps: [Step]
    let tags: [Tag]
    let images: [RecipeImage]
    let author: Author?
    let version: Int
    var categories: [String] = []
    var videos: [RecipeVideo] = []
    /// Where the recipe comes from, in the words of whoever added it ("Grandma's, from her 1972 notebook").
    var provenanceNote: String?
    var originCountryName: String?
    var originRegion: String?

    enum CodingKeys: String, CodingKey {
        case id, name, description, url, servings, prepMinutes, cookMinutes, totalMinutes, notes, systemUsed
        case calories, fat, carbs, protein, recipeIngredients, steps, tags, images, author, version
        case categories, videos, provenanceNote, originCountryName, originRegion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        servings = try c.decodeIfPresent(Int.self, forKey: .servings)
        prepMinutes = try c.decodeIfPresent(Int.self, forKey: .prepMinutes)
        cookMinutes = try c.decodeIfPresent(Int.self, forKey: .cookMinutes)
        totalMinutes = try c.decodeIfPresent(Int.self, forKey: .totalMinutes)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        systemUsed = try c.decodeIfPresent(MeasurementSystem.self, forKey: .systemUsed)
        calories = try c.decodeIfPresent(Int.self, forKey: .calories)
        fat = try c.decodeIfPresent(String.self, forKey: .fat)
        carbs = try c.decodeIfPresent(String.self, forKey: .carbs)
        protein = try c.decodeIfPresent(String.self, forKey: .protein)
        recipeIngredients = try c.decode([RecipeIngredient].self, forKey: .recipeIngredients)
        steps = try c.decode([Step].self, forKey: .steps)
        tags = try c.decode([Tag].self, forKey: .tags)
        images = try c.decode([RecipeImage].self, forKey: .images)
        author = try c.decodeIfPresent(Author.self, forKey: .author)
        version = try c.decode(Int.self, forKey: .version)
        categories = try c.decodeIfPresent([String].self, forKey: .categories) ?? []
        videos = try c.decodeIfPresent([RecipeVideo].self, forKey: .videos) ?? []
        provenanceNote = try c.decodeIfPresent(String.self, forKey: .provenanceNote)
        originCountryName = try c.decodeIfPresent(String.self, forKey: .originCountryName)
        originRegion = try c.decodeIfPresent(String.self, forKey: .originRegion)
    }

    /// The source page, when the recipe came from one.
    var sourceURL: URL? {
        guard let url = url.flatMap(URL.init(string:)), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    /// Videos to watch: the recipe's own, and its source page when that is a video (a recipe imported from YouTube).
    var watchable: [RecipeVideo] {
        var list = videos.sorted { $0.order < $1.order }
        if let source = sourceURL, VideoLink.isVideoSite(source), !list.contains(where: { $0.video == source.absoluteString }) {
            list.insert(RecipeVideo(id: nil, video: source.absoluteString, thumbnail: nil, duration: nil, order: -1), at: 0)
        }
        return list
    }

    var minutes: Int? { totalMinutes ?? RecipeSummary.sum(prepMinutes, cookMinutes) }

    /// A converted recipe keeps lines for both systems; the ones shown are those of `systemUsed`.
    var orderedIngredients: [RecipeIngredient] {
        recipeIngredients.filter { systemUsed == nil || $0.systemUsed == nil || $0.systemUsed == systemUsed }
            .sorted { $0.order < $1.order }
    }

    var orderedSteps: [Step] {
        steps.filter { systemUsed == nil || $0.systemUsed == nil || $0.systemUsed == systemUsed }
            .sorted { $0.order < $1.order }
    }
    var heroImage: String? { images.sorted { $0.order < $1.order }.first?.image }

    struct Author: Decodable, Hashable, Sendable {
        let id: String
        let name: String?
        let image: String?
    }
}

nonisolated enum MeasurementSystem: String, Codable, Sendable {
    case metric, us
}

nonisolated struct RecipeIngredient: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let ingredientName: String
    let amount: Double?
    let unit: String?
    let order: Double
    let ingredientId: String?
    let systemUsed: MeasurementSystem?
    var version: Int?

    /// A `#` line names the part of the recipe below it ("For the sauce") rather than a food.
    var heading: String? { HeadingLine.text(ingredientName) }
}

nonisolated struct Step: Decodable, Hashable, Sendable {
    let step: String
    let order: Double
    let systemUsed: MeasurementSystem?
    let images: [StepImage]?
    var version: Int?
    /// Which ingredient lines the step uses, by the line's `order`.
    var stepIngredients: [StepIngredient]?

    var heading: String? { HeadingLine.text(step) }

    struct StepImage: Codable, Hashable, Sendable {
        var id: String?
        let image: String
        let order: Double?
        var version: Int?
    }

    struct StepIngredient: Codable, Hashable, Sendable {
        var ingredientOrder: Double
        let share: Double
        let order: Double?
    }
}

nonisolated struct RecipeImage: Decodable, Hashable, Sendable {
    let id: String?
    let image: String
    let order: Double
}

/// The server's rule for a Heading row (packages/shared/src/lib/heading-line.ts): leading whitespace,
/// then one or more `#`; its text is the line without the marks and surrounding whitespace.
nonisolated enum HeadingLine {
    static func text(_ line: String) -> String? {
        let trimmed = line.drop { $0.isWhitespace }
        guard trimmed.first == "#" else { return nil }
        return String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct RecipeVideo: Decodable, Hashable, Sendable {
    let id: String?
    let video: String
    let thumbnail: String?
    let duration: Double?
    let order: Double
}

/// What a video address points at: a page on a video site (opened in its app or Safari), or a
/// file on the server (played in the app).
nonisolated enum VideoLink {
    static let sites = ["youtube.com", "youtu.be", "vimeo.com", "tiktok.com", "instagram.com", "facebook.com"]

    static func isVideoSite(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return sites.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    /// The YouTube video id in a watch, short, shorts or embed link.
    static func youTubeID(_ url: URL) -> String? {
        guard let host = url.host()?.lowercased() else { return nil }
        if host.hasSuffix("youtu.be") { return url.pathComponents.dropFirst().first }
        guard host.hasSuffix("youtube.com") else { return nil }
        if let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value {
            return v
        }
        let parts = url.pathComponents
        if let index = parts.firstIndex(where: { ["shorts", "embed", "live"].contains($0) }), index + 1 < parts.count {
            return parts[index + 1]
        }
        return nil
    }

    /// YouTube's own still for a video.
    static func thumbnail(_ url: URL) -> URL? {
        youTubeID(url).flatMap { URL(string: "https://i.ytimg.com/vi/\($0)/hqdefault.jpg") }
    }
}

/// A link that shows one recipe to anyone who has it, no account needed.
nonisolated struct RecipeShare: Decodable, Identifiable, Hashable, Sendable {
    enum Lifetime: String, CaseIterable, Identifiable, Sendable {
        case day = "1day", week = "1week", month = "1month", year = "1year", forever

        var id: String { rawValue }
        var title: String {
            switch self {
            case .day: String(localized: "1 day")
            case .week: String(localized: "1 week")
            case .month: String(localized: "1 month")
            case .year: String(localized: "1 year")
            case .forever: String(localized: "Forever")
            }
        }
    }

    enum Status: String, Decodable, Sendable { case active, expired, revoked }

    let id: String
    let version: Int
    let status: Status
    let createdAt: Date
    let expiresAt: Date?
    let lastAccessedAt: Date?
}
