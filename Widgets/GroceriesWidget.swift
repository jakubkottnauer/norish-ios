import SwiftUI
import WidgetKit

/// What's still to buy on the household's grocery list.
struct GroceriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "groceries", provider: GroceriesProvider()) { entry in
            GroceriesWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
                .widgetURL(URL(string: "norish://groceries"))
        }
        .configurationDisplayName("Groceries")
        .description("What's still to buy.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}

struct GroceriesEntry: TimelineEntry {
    let date: Date
    let groceries: WidgetData.Load<[WidgetData.Grocery]>
}

struct GroceriesProvider: TimelineProvider {
    func placeholder(in context: Context) -> GroceriesEntry {
        GroceriesEntry(date: .now, groceries: .loaded(["2 lemons", "spaghetti", "olive oil", "parmesan"].enumerated().map {
            .init(id: "\($0.offset)", name: $0.element, amount: nil, unit: nil, isDone: false, sortOrder: $0.offset)
        }))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (GroceriesEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        Task { completion(GroceriesEntry(date: .now, groceries: await WidgetData.groceriesToBuy())) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<GroceriesEntry>) -> Void) {
        Task {
            let now = Date.now
            let entry = GroceriesEntry(date: now, groceries: await WidgetData.groceriesToBuy())
            let next = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(30 * 60)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

struct GroceriesWidgetView: View {
    let entry: GroceriesEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch entry.groceries {
        case .signedOut: Message(text: "Sign in to Norish to see your groceries.")
        case .failed: Message(text: "Couldn't reach your Norish server.")
        case .loaded(let items, let asOf):
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: "basket").font(.caption)
                        Text("\(items.count)").font(.title3.weight(.semibold))
                    }
                }
                .accessibilityLabel("^[\(items.count) grocery](inflect: true) to buy")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text("^[\(items.count) item](inflect: true) to buy").font(.headline).widgetAccentable()
                    Text(items.prefix(3).map(\.line).joined(separator: ", "))
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                list(items, asOf: asOf)
            }
        }
    }

    private var limit: Int {
        switch family {
        case .systemSmall: 4
        case .systemLarge: 14
        default: 8
        }
    }

    private func list(_ items: [WidgetData.Grocery], asOf: Date?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Groceries")
                    .font(.system(.headline, design: .serif).weight(.bold))
                Spacer()
                Text("\(items.count)")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(Color(WidgetData.accent))
            }
            if items.isEmpty {
                Spacer()
                Label("All bought", systemImage: "checkmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                AsOf(date: asOf)
            } else {
                let shown = Array(items.prefix(limit))
                let columns = family == .systemSmall ? 1 : 2
                let rows = family == .systemSmall ? shown.count : (shown.count + 1) / 2
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    ForEach(0..<rows, id: \.self) { row in
                        GridRow {
                            ForEach(0..<columns, id: \.self) { column in
                                let index = family == .systemSmall ? row : row + column * rows
                                if index < shown.count {
                                    line(shown[index])
                                } else {
                                    Color.clear.frame(height: 1)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    if items.count > limit {
                        Text("+\(items.count - limit) more")
                    }
                    Spacer(minLength: 0)
                    AsOf(date: asOf)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ item: WidgetData.Grocery) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "circle")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(item.line)
                .font(.subheadline)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
