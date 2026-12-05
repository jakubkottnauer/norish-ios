import Foundation

/// An entry in the household's meal plan (`calendar.listItems`): a recipe or a note on a day and slot.
nonisolated struct PlannedItem: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let date: String
    let slot: Slot
    let sortOrder: Int
    let itemType: String
    let recipeId: String?
    let title: String?
    let recipeName: String?
    let recipeImage: String?
    let servings: Int?
    let version: Int

    var displayTitle: String { recipeName ?? title ?? "" }
    var isRecipe: Bool { itemType == "recipe" && recipeId != nil }

    enum Slot: String, Codable, CaseIterable, Identifiable, Sendable, Comparable {
        var id: String { rawValue }

        case breakfast = "Breakfast", lunch = "Lunch", dinner = "Dinner", snack = "Snack"

        var label: LocalizedStringResource {
            switch self {
            case .breakfast: "Breakfast"
            case .lunch: "Lunch"
            case .dinner: "Dinner"
            case .snack: "Snack"
            }
        }

        var symbol: String {
            switch self {
            case .breakfast: "sunrise"
            case .lunch: "sun.max"
            case .dinner: "moon.stars"
            case .snack: "carrot"
            }
        }

        static func < (a: Slot, b: Slot) -> Bool {
            allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
        }
    }
}

nonisolated enum DayKey {
    /// The calendar day keys are read and written in: Gregorian whatever the device uses (a
    /// Buddhist or Japanese calendar would make "2569-12-05"), in the device's time zone.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// The server's day keys are "YYYY-MM-DD" in the household's calendar, compared as text.
    static func string(_ date: Date, calendar: Calendar = DayKey.calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func date(_ key: String, calendar: Calendar = DayKey.calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
