import SwiftUI

struct PlanScreen: View {
    @Environment(PlanModel.self) private var plan
    @State private var editor = PlanEditor()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if case .failed(let message) = plan.state {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                    if let problem = plan.problem {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 16)
                // One column on a phone; where there's room the days sit side by side, so a meal
                // drags straight onto another day.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 32, alignment: .top)],
                          alignment: .leading, spacing: 26) {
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
            .sheet(item: Binding(get: { editor.editing }, set: { editor.editing = $0 })) { item in
                PlanNoteSheet(day: DayKey.date(item.date) ?? .now, editing: item)
            }
        }
        .environment(editor)
    }
}

private struct DaySection: View {
    let day: Date
    let items: [PlannedItem]

    @Environment(PlanModel.self) private var plan
    @State private var picking = false
    @State private var noting = false
    @State private var targeted = false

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
                Spacer()
                Menu {
                    Button("Add a recipe", systemImage: "fork.knife") { picking = true }
                    Button("Add a note", systemImage: "note.text") { noting = true }
                } label: {
                    Image(systemName: "plus")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .accessibilityLabel("Add to \(day.formatted(.dateTime.weekday(.wide)))")
            }
            if items.isEmpty {
                Text("Nothing planned")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(items) { item in
                    PlannedRow(item: item)
                        .draggable(item.id)
                        .contextMenu { menu(for: item) }
                }
            }
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 24)
                .fill(Color.accentColor.opacity(targeted ? 0.12 : 0))
        }
        .padding(-8)
        .animation(.snappy, value: targeted)
        // Drop a planned item on another day: it keeps its meal.
        .dropDestination(for: String.self) { ids, _ in
            let moved = plan.items.filter { ids.contains($0.id) }
            guard !moved.isEmpty else { return false }
            Task { for item in moved { await plan.move(item, to: day, slot: item.slot) } }
            return true
        } isTargeted: { targeted = $0 }
        .sheet(isPresented: $picking) { RecipePickerSheet(day: day) }
        .sheet(isPresented: $noting) { PlanNoteSheet(day: day) }
    }

    @ViewBuilder private func menu(for item: PlannedItem) -> some View {
        Menu {
            ForEach(PlannedItem.Slot.allCases) { slot in
                Button { Task { await plan.move(item, to: day, slot: slot) } } label: {
                    Label { Text(slot.label) } icon: { Image(systemName: slot.symbol) }
                }
                .disabled(slot == item.slot)
            }
        } label: {
            Label("Change meal", systemImage: "clock.arrow.2.circlepath")
        }
        Menu {
            ForEach(plan.days, id: \.self) { other in
                Button(other.formatted(.dateTime.weekday(.wide).day().month())) {
                    Task { await plan.move(item, to: other, slot: item.slot) }
                }
                .disabled(Calendar.current.isDate(other, inSameDayAs: day))
            }
        } label: {
            Label("Move to another day", systemImage: "calendar")
        }
        if !item.isRecipe {
            NoteEditButton(item: item, day: day)
        }
        Divider()
        Button("Remove from plan", systemImage: "trash", role: .destructive) {
            Task { await plan.remove(item) }
        }
    }
}

/// Opens the note sheet from a context menu, which can't hold a sheet of its own.
private struct NoteEditButton: View {
    let item: PlannedItem
    let day: Date
    @Environment(PlanEditor.self) private var editor

    var body: some View {
        Button("Edit note", systemImage: "pencil") { editor.editing = item }
    }
}

/// The note being edited from a context menu; the screen shows its sheet.
@Observable
final class PlanEditor {
    var editing: PlannedItem?
}

private struct PlannedRow: View {
    let item: PlannedItem
    @Environment(Session.self) private var session

    var body: some View {
        let row = HStack(spacing: 12) {
            RemoteImage(url: session.server.flatMap { ServerAddress.resolve(item.recipeImage, against: $0) }, maxPixelSize: 170) {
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
                    // A recipe opened here must not tell the tab bar a recipe is open: that
                    // turns off this accessory, which takes its sheet down with it.
                    .environment(ChromeState())
            }
        }
    }
}

extension RecipeLink: Identifiable {}
