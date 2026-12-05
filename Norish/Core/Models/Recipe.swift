import Foundation

/// A recipe as `recipes.list` returns it: enough for a card in the library.
struct RecipeSummary: Decodable, Identifiable, Hashable, Sendable {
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

/// One page of `recipes.list`.
struct RecipePage: Decodable, Sendable {
    let recipes: [RecipeSummary]
    let total: Int
    let nextCursor: Int?
}

struct Tag: Decodable, Hashable, Sendable {
    let name: String
}

/// A recipe as `recipes.get` returns it.
struct Recipe: Decodable, Identifiable, Hashable, Sendable {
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

enum MeasurementSystem: String, Codable, Sendable {
    case metric, us
}

struct RecipeIngredient: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let ingredientName: String
    let amount: Double?
    let unit: String?
    let order: Double
    let ingredientId: String?
    let systemUsed: MeasurementSystem?

    /// A `#` line names the part of the recipe below it ("For the sauce") rather than a food.
    var heading: String? { HeadingLine.text(ingredientName) }
}

struct Step: Decodable, Hashable, Sendable {
    let step: String
    let order: Double
    let systemUsed: MeasurementSystem?
    let images: [StepImage]?

    var heading: String? { HeadingLine.text(step) }

    struct StepImage: Decodable, Hashable, Sendable {
        let image: String
        let order: Double?
    }
}

struct RecipeImage: Decodable, Hashable, Sendable {
    let id: String?
    let image: String
    let order: Double
}

/// The server's rule for a Heading row (packages/shared/src/lib/heading-line.ts): leading whitespace,
/// then one or more `#`; its text is the line without the marks and surrounding whitespace.
enum HeadingLine {
    static func text(_ line: String) -> String? {
        let trimmed = line.drop { $0.isWhitespace }
        guard trimmed.first == "#" else { return nil }
        return String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
