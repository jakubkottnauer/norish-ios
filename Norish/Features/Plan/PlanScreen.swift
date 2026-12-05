import SwiftUI

struct PlanScreen: View {
    @Environment(PlanModel.self) private var plan

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if case .failed(let message) = plan.state {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                    ForEach(plan.days, id: \.self) { day in
                        DaySection(day: day, items: plan.items(on: day))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle("Plan")
            .tabRoot()
            .refreshable { await plan.loadWeek() }
            .navigationDestination(for: RecipeLink.self) { RecipeDetailView(id: $0.id, preview: nil) }
        }
    }
}

private struct DaySection: View {
    let day: Date
    let items: [PlannedItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(day, format: .dateTime.weekday(.wide))
                    .font(.system(.title3, design: .serif).weight(.bold))
                Text(day, format: .dateTime.day().month())
                    .foregroundStyle(.secondary)
                if Calendar.current.isDateInToday(day) {
                    Text("Today")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .glassEffect(.regular.tint(.accentColor.opacity(0.4)), in: .capsule)
                }
            }
            if items.isEmpty {
                Text("Nothing planned")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(items) { item in PlannedRow(item: item) }
            }
        }
    }
}

private struct PlannedRow: View {
    let item: PlannedItem
    @Environment(Session.self) private var session

    var body: some View {
        let row = HStack(spacing: 12) {
            RemoteImage(url: session.server.flatMap { ServerAddress.resolve(item.recipeImage, against: $0) }) {
                if item.isRecipe {
                    RecipePlaceholder(name: item.displayTitle)
                } else {
                    Color(.secondarySystemFill).overlay { Image(systemName: "note.text").foregroundStyle(.secondary) }
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 2) {
                Label { Text(item.slot.label) } icon: { Image(systemName: item.slot.symbol) }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(item.displayTitle)
                    .font(.headline)
                    .lineLimit(2)
            }
            Spacer()
            if item.isRecipe {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.footnote.weight(.semibold))
            }
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))

        if let recipeId = item.recipeId, item.isRecipe {
            NavigationLink(value: RecipeLink(id: recipeId)) { row }.buttonStyle(.plain)
        } else {
            row
        }
    }
}

/// Above the tab bar: tonight's dinner, one tap from its recipe.
struct TonightAccessory: View {
    let item: PlannedItem?
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var opened: RecipeLink?

    var body: some View {
        if let item {
            Button {
                opened = item.recipeId.map(RecipeLink.init)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.slot.symbol)
                        .foregroundStyle(.tint)
                    if placement == .expanded {
                        Text(item.slot.label).foregroundStyle(.secondary)
                    }
                    Text(item.displayTitle)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .sheet(item: $opened) { link in
                NavigationStack { RecipeDetailView(id: link.id, preview: nil) }
            }
        }
    }
}

extension RecipeLink: Identifiable {}
