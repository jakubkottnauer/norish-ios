import Foundation

/// A recipe's nutrition per serving (`recipes.nutrition`): its own numbers, else a total the
/// server worked out from its ingredient lines for the reader's household.
nonisolated struct RecipeNutrition: Decodable, Sendable {
    enum Source: String, Decodable, Sendable { case supplied, workedOut = "worked-out", none }

    struct PerServing: Decodable, Sendable {
        let calories: Double?
        let fat: Double?
        let carbs: Double?
        let protein: Double?
        let extras: [String: Double]?
    }

    struct LeftOut: Decodable, Hashable, Sendable {
        let name: String
        let reason: String
        let estimatedByAI: Bool

        var why: String {
            if estimatedByAI { return String(localized: "estimated by AI") }
            switch reason {
            case "seasoning": return String(localized: "seasoning")
            case "no-amount": return String(localized: "no amount")
            case "no-size": return String(localized: "no weight for this measure")
            case "no-spoon-weight": return String(localized: "no spoon weight yet")
            case "no-piece-weight": return String(localized: "no piece weight yet")
            default: return String(localized: "no numbers yet")
            }
        }
    }

    let source: Source
    let perServing: PerServing?
    let estimated: Bool
    let leftOut: [LeftOut]
    let credits: [String]
    let extrasCoverage: [String: Double]?

    /// The extra nutrients worth a row, in the order a label lists them, with their units.
    static let extras: [(key: String, name: LocalizedStringResource, unit: String)] = [
        ("saturatedFat", "of which saturates", "g"),
        ("sugars", "of which sugars", "g"),
        ("fiber", "Fiber", "g"),
        ("sodium", "Sodium", "mg"),
        ("cholesterol", "Cholesterol", "mg"),
        ("potassium", "Potassium", "mg"),
        ("calcium", "Calcium", "mg"),
        ("iron", "Iron", "mg"),
        ("vitaminC", "Vitamin C", "mg"),
        ("vitaminA", "Vitamin A", "µg"),
    ]

    /// Where a worked-out total took its numbers from, as the datasets name themselves.
    var creditNames: [String] {
        let names = [
            "ciqual": "CIQUAL 2025", "ciqual-2020": "CIQUAL 2020", "calnut": "CALNUT 2020",
            "usda": "USDA FoodData Central", "cofid": "CoFID 2021", "off": "Open Food Facts",
        ]
        return credits.compactMap { names[$0] }
    }

    /// Whether an extra nutrient's value covers every counted ingredient; below that it may be low.
    func isComplete(_ key: String) -> Bool { (extrasCoverage?[key] ?? 1) >= 1 }
}
