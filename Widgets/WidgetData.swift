import Foundation

/// What the widgets read from the server, with the sign-in the app keeps in the shared Keychain.
/// Only the fields a widget shows are decoded, so a server change elsewhere can't break them.
enum WidgetData {
    enum Load<Value> {
        case signedOut
        case failed
        case loaded(Value)
    }

    struct Meal: Decodable, Hashable {
        let date: String
        let slot: String
        let recipeId: String?
        let title: String?
        let recipeName: String?

        var name: String { recipeName ?? title ?? "" }

        static let slots = ["Breakfast", "Lunch", "Dinner", "Snack"]

        var slotOrder: Int { Self.slots.firstIndex(of: slot) ?? Self.slots.count }

        var symbol: String {
            switch slot {
            case "Breakfast": "sunrise"
            case "Lunch": "sun.max"
            case "Dinner": "moon.stars"
            default: "carrot"
            }
        }

        var slotLabel: String {
            switch slot {
            case "Breakfast": String(localized: "Breakfast")
            case "Lunch": String(localized: "Lunch")
            case "Dinner": String(localized: "Dinner")
            default: String(localized: "Snack")
            }
        }
    }

    struct Grocery: Decodable, Hashable {
        let id: String
        let name: String?
        let amount: Double?
        let unit: String?
        let isDone: Bool
        let sortOrder: Int

        var line: String {
            let quantity = IngredientFormat.quantity(amount: amount, unit: unit, scale: 1)
            return [quantity, name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    private static var client: TRPCClient? {
        SignInStore.load().map { TRPCClient(server: $0.server, credential: $0.credential) }
    }

    static func todaysMeals(on day: Date = .now) async -> Load<[Meal]> {
        guard let client else { return .signedOut }
        struct Input: Encodable, Sendable { let startISO: String; let endISO: String }
        let key = dayKey(day)
        do {
            let meals: [Meal] = try await client.query("calendar.listItems", input: Input(startISO: key, endISO: key))
            return .loaded(meals.filter { $0.date == key }.sorted { $0.slotOrder < $1.slotOrder })
        } catch {
            return .failed
        }
    }

    static func groceriesToBuy() async -> Load<[Grocery]> {
        guard let client else { return .signedOut }
        struct List: Decodable { let groceries: [Grocery] }
        do {
            let list: List = try await client.query("groceries.list")
            return .loaded(list.groceries.filter { !$0.isDone }.sorted { $0.sortOrder < $1.sortOrder })
        } catch {
            return .failed
        }
    }

    /// The server's day keys are "YYYY-MM-DD" in the household's calendar.
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static let accent = "AccentColor"
}
