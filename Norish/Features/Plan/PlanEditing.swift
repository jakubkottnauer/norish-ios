import SwiftUI

/// From a recipe: picks the day and meal to cook it.
struct AddToPlanSheet: View {
    let recipeId: String
    let name: String

    @Environment(PlanModel.self) private var plan
    @Environment(\.dismiss) private var dismiss
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var slot = PlannedItem.Slot.dinner
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Day", selection: $day, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                }
                Section {
                    SlotPicker(slot: $slot)
                } footer: {
                    let planned = plan.items(on: day).filter { $0.slot == slot }
                    if !planned.isEmpty {
                        Text("Also planned: \(planned.map(\.displayTitle).formatted(.list(type: .and)))")
                    }
                }
            }
            .navigationTitle("Add to plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark", role: .confirm) {
                        saving = true
                        Task {
                            await plan.add(recipeId: recipeId, on: day, slot: slot)
                            dismiss()
                        }
                    }
                    .disabled(saving)
                    .accessibilityIdentifier("plan-add")
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// Breakfast, lunch, dinner or snack, as a segmented row.
struct SlotPicker: View {
    @Binding var slot: PlannedItem.Slot

    var body: some View {
        Picker("Meal", selection: $slot) {
            ForEach(PlannedItem.Slot.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }
}

/// From a day in the plan: finds a recipe in the library to put on it.
struct RecipePickerSheet: View {
    let day: Date

    @Environment(PlanModel.self) private var plan
    @Environment(\.dismiss) private var dismiss
    @State private var slot = PlannedItem.Slot.dinner
    @State private var query = ""
    @State private var results: [RecipeSummary] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SlotPicker(slot: $slot)
                }
                Section {
                    if results.isEmpty && !loading {
                        ContentUnavailableView.search(text: query)
                    }
                    ForEach(results) { recipe in
                        Button {
                            Task {
                                await plan.add(recipeId: recipe.id, on: day, slot: slot)
                                dismiss()
                            }
                        } label: {
                            PickerRow(recipe: recipe)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search recipes")
            .navigationTitle(Text(day, format: .dateTime.weekday(.wide).day().month()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
            .task(id: query) {
                // Wait for typing to pause before asking the server.
                if !query.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled else { return }
                loading = true
                if let page = try? await plan.api.recipes(search: query, limit: 60) {
                    results = page.recipes
                }
                loading = false
            }
        }
    }
}

private struct PickerRow: View {
    let recipe: RecipeSummary
    @Environment(Session.self) private var session

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(url: session.server.flatMap { ServerAddress.resolve(recipe.image, against: $0) }) {
                RecipePlaceholder(name: recipe.name)
            }
            .frame(width: 48, height: 48)
            .clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.name).font(.headline).lineLimit(2)
                if let minutes = recipe.totalMinutes, minutes > 0 {
                    Text(DurationFormat.minutes(minutes)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "plus.circle.fill").foregroundStyle(.tint).font(.title3)
        }
        .contentShape(.rect)
    }
}

/// A note on a day: "eating out", "leftovers".
struct PlanNoteSheet: View {
    let day: Date
    var editing: PlannedItem?

    @Environment(PlanModel.self) private var plan
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var slot = PlannedItem.Slot.dinner
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("Leftovers, eating out…", text: $text)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(save)
                if editing == nil {
                    Section { SlotPicker(slot: $slot) }
                }
            }
            .navigationTitle(editing == nil ? "Add a note" : "Edit note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm, action: save)
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                text = editing?.title ?? ""
                focused = true
            }
        }
        .presentationDetents([.height(260)])
    }

    private func save() {
        let title = text.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        Task {
            if let editing {
                await plan.rename(editing, to: title)
            } else {
                await plan.add(recipeId: nil, title: title, on: day, slot: slot)
            }
            dismiss()
        }
    }
}
