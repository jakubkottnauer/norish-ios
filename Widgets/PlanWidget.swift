import SwiftUI
import WidgetKit

/// Today's meals from the household's plan.
struct PlanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "plan", provider: PlanProvider()) { entry in
            PlanWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
                .widgetURL(URL(string: "norish://plan"))
        }
        .configurationDisplayName("Today's Meals")
        .description("What the meal plan has for today.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct PlanEntry: TimelineEntry {
    let date: Date
    let meals: WidgetData.Load<[WidgetData.Meal]>
}

struct PlanProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlanEntry {
        PlanEntry(date: .now, meals: .loaded([
            .init(date: "", slot: "Lunch", recipeId: nil, title: "Tomato soup", recipeName: nil),
            .init(date: "", slot: "Dinner", recipeId: nil, title: "Lemon garlic pasta", recipeName: nil),
        ]))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (PlanEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        Task { completion(PlanEntry(date: .now, meals: await WidgetData.todaysMeals())) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<PlanEntry>) -> Void) {
        Task {
            let entry = PlanEntry(date: .now, meals: await WidgetData.todaysMeals())
            // Read again in half an hour, and just after midnight when the day changes.
            let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400)).addingTimeInterval(60)
            let next = min(midnight, .now.addingTimeInterval(30 * 60))
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

struct PlanWidgetView: View {
    let entry: PlanEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch entry.meals {
        case .signedOut: Message(text: "Sign in to Norish to see your plan.")
        case .failed: Message(text: "Couldn't reach your Norish server.")
        case .loaded(let meals):
            switch family {
            case .accessoryInline:
                if let meal = meals.last(where: { $0.slot == "Dinner" }) ?? meals.first {
                    Label(meal.name, systemImage: meal.symbol)
                } else {
                    Text("Nothing planned")
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today").font(.headline).widgetAccentable()
                    if meals.isEmpty {
                        Text("Nothing planned").foregroundStyle(.secondary)
                    } else {
                        ForEach(meals.prefix(2), id: \.self) { meal in
                            Label(meal.name, systemImage: meal.symbol).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                list(meals)
            }
        }
    }

    private func list(_ meals: [WidgetData.Meal]) -> some View {
        let limit = family == .systemSmall ? 3 : 4
        return VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
            HStack {
                Text("Today")
                    .font(.system(.headline, design: .serif).weight(.bold))
                Spacer()
                Image(systemName: "calendar").foregroundStyle(Color(WidgetData.accent))
            }
            if meals.isEmpty {
                Spacer()
                Text("Nothing planned yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(meals.prefix(limit), id: \.self) { meal in
                    row(meal)
                }
                Spacer(minLength: 0)
                if meals.count > limit {
                    Text("+\(meals.count - limit) more").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ meal: WidgetData.Meal) -> some View {
        let content = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: meal.symbol)
                .foregroundStyle(Color(WidgetData.accent))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                if family != .systemSmall {
                    Text(meal.slotLabel).font(.caption2).foregroundStyle(.secondary)
                }
                Text(meal.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(family == .systemSmall ? 2 : 1)
            }
        }
        if let id = meal.recipeId, let url = URL(string: "norish://recipe/\(id)") {
            Link(destination: url) { content }
        } else {
            content
        }
    }
}

struct Message: View {
    let text: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "fork.knife").foregroundStyle(Color(WidgetData.accent))
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
