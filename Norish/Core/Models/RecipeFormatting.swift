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

enum DurationFormat {
    static func minutes(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
