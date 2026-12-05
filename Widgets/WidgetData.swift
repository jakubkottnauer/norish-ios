import Foundation

/// What the widgets read from the server, with the sign-in the app keeps in the shared Keychain.
/// Only the fields a widget shows are decoded, so a server change elsewhere can't break them.
enum WidgetData {
    enum Load<Value> {
        case signedOut
        case failed
        /// `asOf` is set when the server couldn't be reached and this is what it last sent, then.
        case loaded(Value, asOf: Date? = nil)
    }

    nonisolated struct Meal: Codable, Hashable, Sendable {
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

    nonisolated struct Grocery: Codable, Hashable, Sendable {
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

    /// A widget has only a few seconds to make its timeline, so it gives up on the server sooner
    /// than the app does (`URLSession.norish` waits 30 s) and shows what it saw last.
    nonisolated private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }()

    private static func client(_ signIn: StoredSignIn) -> TRPCClient {
        TRPCClient(server: signIn.server, credential: signIn.credential, session: session)
    }

    /// The meals planned on each of `days`, read in one go (the plan widget asks for today and
    /// tomorrow, so it can turn over at midnight on its own).
    static func meals(on days: [Date]) async -> [Load<[Meal]>] {
        let keys = days.map { dayKey($0) }
        guard let signIn = SignInStore.load(), let first = keys.min(), let last = keys.max() else {
            return keys.map { _ in .signedOut }
        }
        struct Input: Encodable, Sendable { let startISO: String; let endISO: String }
        func split(_ meals: [Meal], asOf: Date?) -> [Load<[Meal]>] {
            keys.map { key in
                .loaded(meals.filter { $0.date == key }.sorted { $0.slotOrder < $1.slotOrder }, asOf: asOf)
            }
        }
        do {
            let meals: [Meal] = try await client(signIn).query(
                "calendar.listItems", input: Input(startISO: first, endISO: last)
            )
            Cache.save(PlanCache(days: keys, meals: meals), as: .plan, server: signIn.server)
            return split(meals, asOf: nil)
        } catch APIError.unauthorized {
            Cache.clear()
            return keys.map { _ in .signedOut }
        } catch {
            guard let cached = Cache.load(PlanCache.self, as: .plan, server: signIn.server) else {
                return keys.map { _ in .failed }
            }
            // Only the days the saved plan covered; for any other day it knows nothing.
            return zip(keys, split(cached.value.meals, asOf: cached.saved)).map { key, load in
                cached.value.days.contains(key) ? load : .failed
            }
        }
    }

    static func groceriesToBuy() async -> Load<[Grocery]> {
        guard let signIn = SignInStore.load() else { return .signedOut }
        nonisolated struct List: Decodable, Sendable { let groceries: [Grocery] }
        func toBuy(_ groceries: [Grocery], asOf: Date?) -> Load<[Grocery]> {
            .loaded(groceries.filter { !$0.isDone }.sorted { $0.sortOrder < $1.sortOrder }, asOf: asOf)
        }
        do {
            let list: List = try await client(signIn).query("groceries.list")
            Cache.save(list.groceries, as: .groceries, server: signIn.server)
            return toBuy(list.groceries, asOf: nil)
        } catch APIError.unauthorized {
            Cache.clear()
            return .signedOut
        } catch {
            guard let cached = Cache.load([Grocery].self, as: .groceries, server: signIn.server) else { return .failed }
            return toBuy(cached.value, asOf: cached.saved)
        }
    }

    /// The server's day keys are "YYYY-MM-DD" in the household's calendar: Gregorian, whatever
    /// calendar the phone is set to, with the phone's time zone deciding when a day starts.
    static func dayKey(_ date: Date) -> String {
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    nonisolated struct PlanCache: Codable {
        let days: [String]
        let meals: [Meal]
    }

    /// The last list and plan the server sent, so a widget away from a server on the home network
    /// still shows them. Kept in the widget extension's own defaults: only the widgets read it.
    enum Cache {
        enum Kind: String { case plan, groceries }

        struct Saved<Value: Codable>: Codable {
            let server: URL
            let saved: Date
            let value: Value
        }

        static func save<Value: Codable>(_ value: Value, as kind: Kind, server: URL, defaults: UserDefaults = .standard) {
            let saved = Saved(server: server, saved: .now, value: value)
            if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: key(kind)) }
        }

        /// What was saved for this server; another server's (a different sign-in) is not shown.
        static func load<Value: Codable>(
            _: Value.Type, as kind: Kind, server: URL, defaults: UserDefaults = .standard
        ) -> Saved<Value>? {
            guard let data = defaults.data(forKey: key(kind)),
                  let saved = try? JSONDecoder().decode(Saved<Value>.self, from: data),
                  saved.server == server
            else { return nil }
            return saved
        }

        static func clear(defaults: UserDefaults = .standard) {
            for kind in [Kind.plan, .groceries] { defaults.removeObject(forKey: key(kind)) }
        }

        private static func key(_ kind: Kind) -> String { "widgetCache.\(kind.rawValue)" }
    }

    static let accent = "AccentColor"
}
