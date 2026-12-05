import Foundation

/// A line on the household's grocery list (`groceries.list`).
nonisolated struct Grocery: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String?
    var amount: Double?
    var unit: String?
    var isDone: Bool
    var sortOrder: Int
    var version: Int
    var storeId: String?
    var recipeIngredientId: String?
    var recurringGroceryId: String?
    /// The catalogue food the line names, once the server has read it.
    var ingredientId: String?

    var displayName: String { name?.isEmpty == false ? name! : String(localized: "Unnamed item") }

    var quantity: String? { IngredientFormat.quantity(amount: amount, unit: unit, scale: 1) }

    /// The line as a person would type it, "500 g coffee beans": what an edit starts from and
    /// what the server reads back into an amount, unit and name.
    var raw: String { [quantity, name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
}

/// How often a grocery comes back on the list once ticked off.
nonisolated struct RecurringGrocery: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let version: Int
    let recurrenceRule: Repeat.Rule
    let recurrenceInterval: Int

    var repeats: Repeat { Repeat(rule: recurrenceRule, interval: recurrenceInterval) }
}

nonisolated struct Repeat: Hashable, Sendable {
    enum Rule: String, Codable, Sendable { case day, week, month, year }
    var rule: Rule
    var interval: Int

    /// The choices the edit sheet offers.
    static let choices: [Repeat] = [
        Repeat(rule: .day, interval: 1), Repeat(rule: .week, interval: 1), Repeat(rule: .week, interval: 2),
        Repeat(rule: .month, interval: 1),
    ]

    var label: String {
        switch (rule, interval) {
        case (.day, 1): String(localized: "Every day")
        case (.week, 1): String(localized: "Every week")
        case (.week, 2): String(localized: "Every 2 weeks")
        case (.month, 1): String(localized: "Every month")
        case (.year, 1): String(localized: "Every year")
        case (.day, let n): String(localized: "Every \(n) days")
        case (.week, let n): String(localized: "Every \(n) weeks")
        case (.month, let n): String(localized: "Every \(n) months")
        case (.year, let n): String(localized: "Every \(n) years")
        }
    }
}

nonisolated struct GroceryList: Decodable, Sendable {
    struct RecipeRef: Decodable, Hashable, Sendable {
        let recipeId: String
        let recipeName: String
    }

    let groceries: [Grocery]
    let recurringGroceries: [RecurringGrocery]
    let recipeMap: [String: RecipeRef]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groceries = try c.decode([Grocery].self, forKey: .groceries)
        recurringGroceries = (try? c.decode([RecurringGrocery].self, forKey: .recurringGroceries)) ?? []
        recipeMap = try c.decode([String: RecipeRef].self, forKey: .recipeMap)
    }

    enum CodingKeys: String, CodingKey { case groceries, recurringGroceries, recipeMap }
}

/// A row of a mutation the server answers with `{success, stale}`: stale means someone else
/// changed the row first, so the list should be read again.
nonisolated struct MutationResult: Decodable, Sendable {
    let success: Bool
    let stale: Bool?
}

/// A Store from `stores.list`; only what the list needs to title a group.
nonisolated struct Store: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let sortOrder: Int?
}

/// A grocery line as typed ("2 kg potatoes"), split into amount, unit and name the way the web
/// client does before it creates a repeating item (the server parses plain lines itself).
nonisolated struct GroceryText: Equatable {
    var name: String
    var amount: Double?
    var unit: String?

    private static let units: Set<String> = [
        "g", "kg", "mg", "ml", "l", "dl", "cl", "oz", "lb", "lbs",
        "tsp", "tbsp", "cup", "cups", "pc", "pcs", "piece", "pieces",
        "pack", "packs", "can", "cans", "bottle", "bottles", "bunch", "jar", "jars",
        "tablespoon", "tablespoons", "teaspoon", "teaspoons", "clove", "cloves", "pinch",
        "slice", "slices", "handful", "fl", "pint", "pints", "quart", "gallon", "stick", "sticks",
    ]

    init(name: String, amount: Double?, unit: String?) {
        self.name = name
        self.amount = amount
        self.unit = unit
    }

    init(_ raw: String, isUnit: ((String) -> Bool)? = nil) {
        var words = raw.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        name = raw.trimmingCharacters(in: .whitespaces)
        guard let first = words.first else { return }

        // "500g" is an amount and a unit in one word.
        let digits = first.prefix { $0.isNumber || $0 == "." || $0 == "," || $0 == "/" }
        guard !digits.isEmpty, let value = Self.number(String(digits)) else { return }
        let rest = String(first.dropFirst(digits.count))
        words.removeFirst()
        amount = value

        if !rest.isEmpty {
            unit = rest
        } else if let next = words.first, Self.units.contains(next.lowercased()) || isUnit?(next) == true {
            unit = next
            words.removeFirst()
        }
        if words.isEmpty {
            // Nothing after the amount: keep the line as the name.
            amount = nil
            unit = nil
            return
        }
        name = words.joined(separator: " ")
    }

    private static func number(_ text: String) -> Double? {
        let parts = text.split(separator: "/")
        if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), b != 0 { return a / b }
        return Double(text.replacingOccurrences(of: ",", with: "."))
    }
}
