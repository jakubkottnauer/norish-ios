import Foundation

/// Rows under the Heading that opens them. Rows before any Heading form a section with no title.
struct RecipeSection<Row: Hashable>: Hashable, Identifiable {
    let id: Int
    let title: String?
    let rows: [Row]

    static func group(_ rows: [Row], heading: (Row) -> String?) -> [RecipeSection<Row>] {
        var sections: [RecipeSection<Row>] = []
        var title: String?
        var current: [Row] = []

        func close() {
            if title != nil || !current.isEmpty {
                sections.append(RecipeSection(id: sections.count, title: title, rows: current))
            }
        }

        for row in rows {
            if let text = heading(row) {
                close()
                title = text
                current = []
            } else {
                current.append(row)
            }
        }
        close()
        return sections
    }
}

enum IngredientFormat {
    static func unit(_ unit: String?, amount: Double = 1) -> String? {
        guard let unit, !unit.isEmpty else { return nil }
        return UnitTable.shared.label(for: unit, plural: amount > 1) ?? unit.replacingOccurrences(of: "_", with: " ")
    }

    /// "250 g", "1½", "0.25 tsp" → the amount scaled to the servings asked for, then its unit.
    static func quantity(amount: Double?, unit: String?, scale: Double) -> String? {
        guard let amount else { return nil }
        let number = Self.number(amount * scale)
        if let label = Self.unit(unit, amount: amount * scale) {
            return "\(number) \(label)"
        }
        return number
    }

    static func number(_ value: Double) -> String {
        let whole = value.rounded(.down)
        let fraction = value - whole
        // Kitchen fractions read better than decimals for small amounts.
        let glyphs: [(Double, String)] = [(0.125, "⅛"), (0.25, "¼"), (1.0 / 3, "⅓"), (0.5, "½"), (2.0 / 3, "⅔"), (0.75, "¾")]
        if value < 20, fraction > 0.01,
           let glyph = glyphs.first(where: { abs($0.0 - fraction) < 0.02 }) {
            return whole == 0 ? glyph.1 : "\(Int(whole))\(glyph.1)"
        }
        if abs(fraction) < 0.01 || fraction > 0.99 {
            return String(Int(value.rounded()))
        }
        return value.formatted(.number.precision(.fractionLength(0...1)))
    }
}

enum DurationFormat {
    static func minutes(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// Norish's unit table (packages/config/src/units.default.json, bundled): the short and plural name
/// of each unit id in each language, read for the device's language with English as the fallback.
final class UnitTable: Sendable {
    static let shared = UnitTable()

    private struct Entry: Decodable {
        struct Name: Decodable { let locale: String; let name: String }
        let short: [Name]?
        let plural: [Name]?
    }

    private let entries: [String: Entry]
    private let language = Locale.current.language.languageCode?.identifier ?? "en"

    init(bundle: Bundle = .main) {
        let url = bundle.url(forResource: "units", withExtension: "json")
        entries = url.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// Whether a word names a unit: its id, or a short or plural name in any language.
    func isUnit(_ word: String) -> Bool {
        let word = word.lowercased()
        if entries[word] != nil { return true }
        return entries.values.contains { entry in
            (entry.short ?? []).contains { $0.name.lowercased() == word }
                || (entry.plural ?? []).contains { $0.name.lowercased() == word }
        }
    }

    func label(for id: String, plural: Bool) -> String? {
        guard let entry = entries[id.lowercased()] else { return nil }
        func pick(_ names: [Entry.Name]?) -> String? {
            names?.first { $0.locale == language }?.name ?? names?.first { $0.locale == "en" }?.name
        }
        // A short name ("g", "tbsp") reads the same for any amount; spelled-out ones take the plural.
        let short = pick(entry.short)
        if plural, let short, short.count > 4, let many = pick(entry.plural) { return many }
        return short
    }
}
