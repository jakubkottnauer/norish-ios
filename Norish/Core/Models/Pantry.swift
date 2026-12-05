import Foundation

/// A food the household keeps at home (`pantry.list`). It holds no amount: it is there so a
/// recipe's staples aren't bought again every week.
nonisolated struct PantryItem: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let userId: String
    let ingredientId: String
    let name: String
    let version: Int
    /// The more general foods this one is a kind of, nearest first: "red onion" covers "onion".
    let ancestorIds: [String]
    let localeNames: [String: String]
    /// Its names, folded for comparing, worked out once rather than per comparison.
    let names: Set<String>

    var displayName: String { FoodName.display(name, localeNames) }

    enum CodingKeys: String, CodingKey { case id, userId, ingredientId, name, version, ancestorIds, localeNames }

    init(id: String, userId: String, ingredientId: String, name: String, version: Int,
         ancestorIds: [String], localeNames: [String: String]) {
        self.id = id
        self.userId = userId
        self.ingredientId = ingredientId
        self.name = name
        self.version = version
        self.ancestorIds = ancestorIds
        self.localeNames = localeNames
        names = Set(([name] + localeNames.values).map(FoodName.fold))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        userId = try c.decode(String.self, forKey: .userId)
        ingredientId = try c.decode(String.self, forKey: .ingredientId)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decode(Int.self, forKey: .version)
        ancestorIds = try c.decode([String].self, forKey: .ancestorIds)
        localeNames = try c.decode([String: String].self, forKey: .localeNames)
        names = Set(([name] + localeNames.values).map(FoodName.fold))
    }

    /// Whether this kept food covers a recipe line: the same food, or a kind of it, never the
    /// reverse. A line the server hasn't read yet is matched on its name.
    func covers(ingredientId lineFood: String?, name lineName: String) -> Bool {
        if let lineFood { return lineFood == ingredientId || ancestorIds.contains(lineFood) }
        return names.contains(FoodName.fold(lineName))
    }

    /// Whether a grocery still to buy is this same food: then the food is on the list.
    /// A kind of it doesn't count, because red onions bought for one recipe restock nobody's onions.
    func isOnTheList(_ grocery: Grocery) -> Bool {
        guard !grocery.isDone else { return false }
        if let food = grocery.ingredientId { return food == ingredientId }
        guard let name = grocery.name, !FoodName.fold(name).isEmpty else { return false }
        return names.contains(FoodName.fold(name))
    }
}

/// A food the household's recipes use that its pantry doesn't cover (`pantry.suggestions`).
nonisolated struct PantrySuggestion: Decodable, Identifiable, Hashable, Sendable {
    let ingredientId: String
    let name: String
    let localeNames: [String: String]
    let recipeCount: Int

    var id: String { ingredientId }
    var displayName: String { FoodName.display(name, localeNames) }
}

nonisolated enum FoodName {
    private static let language = Locale.current.language.languageCode?.identifier ?? "en"

    /// A food's name in the reader's language when the catalogue has one.
    static func display(_ name: String, _ localeNames: [String: String]) -> String {
        localeNames[language] ?? name
    }

    /// A name folded for comparing: case, accents and spacing don't count.
    static func fold(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// The household the user belongs to (`households.get`).
nonisolated struct HouseholdInfo: Decodable, Sendable {
    let household: Household?
    let currentUserId: String

    struct Household: Decodable, Identifiable, Sendable {
        let id: String
        let name: String
        let version: Int
        /// Only an admin is sent the code, and only while it hasn't expired.
        let joinCode: String?
        let joinCodeExpiresAt: Date?
        let users: [Member]
        let allergies: [String]
    }

    struct Member: Decodable, Identifiable, Hashable, Sendable {
        let id: String
        let name: String?
        let isAdmin: Bool
        let version: Int

        var displayName: String { name?.isEmpty == false ? name! : String(localized: "Unnamed member") }
    }

    var isAdmin: Bool { household?.users.first { $0.id == currentUserId }?.isAdmin == true }
}
