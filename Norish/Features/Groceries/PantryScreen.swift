import SwiftUI

/// The foods the household keeps at home. One field both narrows them and adds a new one;
/// a kept food that runs out goes on the list with one tap, and stays kept.
struct PantryScreen: View {
    @Environment(PantryModel.self) private var pantry
    @Environment(GroceriesModel.self) private var groceries
    @State private var draft = ""
    @State private var problem: String?
    @State private var putOnList = 0
    @FocusState private var typing: Bool

    private var typed: String { draft.trimmingCharacters(in: .whitespaces) }

    private var shown: [PantryItem] {
        let query = FoodName.fold(typed)
        guard !query.isEmpty else { return pantry.sorted }
        return pantry.sorted.filter { FoodName.fold($0.displayName).contains(query) || FoodName.fold($0.name).contains(query) }
    }

    /// Typed text that isn't already a kept food's name can be added.
    private var canAdd: Bool {
        !typed.isEmpty && !pantry.items.contains { FoodName.fold($0.displayName) == FoodName.fold(typed) }
    }

    var body: some View {
        List {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }

            Section {
                ForEach(shown) { item in row(item) }
                    .onDelete { offsets in
                        let items = shown
                        Task { for offset in offsets { await pantry.remove(items[offset]) } }
                    }
            } footer: {
                if pantry.state == .loaded {
                    if pantry.items.isEmpty {
                        Text("Add the staples you keep at home, like salt, olive oil or rice. When you add a recipe to your groceries, they're left off the list.")
                    } else if shown.isEmpty {
                        Text("Nothing kept by that name. Press return to add it.")
                    }
                }
            }

            let suggestions = pantry.suggestions.filter { suggestion in
                typed.isEmpty || FoodName.fold(suggestion.displayName).contains(FoodName.fold(typed))
            }
            if !suggestions.isEmpty {
                Section("From your recipes") {
                    ForEach(suggestions.prefix(15)) { suggestion in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.displayName)
                                Text("In ^[\(suggestion.recipeCount) recipe](inflect: true)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Keep \(suggestion.displayName)", systemImage: "plus.circle.fill") {
                                Task { await run { try await pantry.keep(suggestion) } }
                            }
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            .buttonStyle(.borderless)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .readableWidth()
        .navigationTitle("Pantry")
        .animation(.snappy, value: pantry.items)
        .overlay { if pantry.state == .loading { ProgressView() } }
        .task { await pantry.load() }
        .refreshable { await pantry.load() }
        .sensoryFeedback(.success, trigger: putOnList)
        .safeAreaInset(edge: .bottom) { field }
    }

    private func row(_ item: PantryItem) -> some View {
        HStack {
            Text(item.displayName)
            Spacer()
            if groceries.items.contains(where: item.isOnTheList) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                    Text("On the list")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            } else {
                Button("Put on the list", systemImage: "cart.badge.plus") {
                    Task {
                        await run {
                            _ = try await groceries.create(named: item.displayName)
                            await groceries.load()
                            putOnList += 1
                        }
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .accessibilityHint("You've run out: \(item.displayName) goes on the grocery list and stays in your pantry.")
            }
        }
        .swipeActions {
            Button("Remove", systemImage: "trash", role: .destructive) { Task { await pantry.remove(item) } }
        }
    }

    /// Narrows the pantry while typing; return keeps the food.
    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find or add a food", text: $draft)
                .focused($typing)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .onSubmit(add)
                .accessibilityIdentifier("pantry-name")
            if canAdd {
                Button("Keep", systemImage: "plus.circle.fill", action: add)
                    .labelStyle(.iconOnly)
                    .font(.title3)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .frame(maxWidth: ReadableWidth.standard)
        .padding(.bottom, 8)
    }

    private func add() {
        guard canAdd else { return }
        let name = typed
        draft = ""
        typing = true
        Task { await run { try await pantry.keep(named: name) } }
    }

    private func run(_ work: () async throws -> Void) async {
        do {
            try await work()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Picks which of a recipe's lines go on the grocery list. Lines the pantry covers are shown
/// apart and left off unless ticked.
struct AddRecipeToGroceriesSheet: View {
    let recipe: Recipe
    let scale: Double
    let added: () -> Void
    @Environment(PantryModel.self) private var pantry
    @Environment(GroceriesModel.self) private var groceries
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []
    @State private var ready = false
    @State private var saving = false
    @State private var problem: String?

    private var lines: [RecipeIngredient] { recipe.orderedIngredients.filter { $0.heading == nil } }
    private var toBuy: [RecipeIngredient] { lines.filter { pantry.covering($0) == nil } }
    private var kept: [RecipeIngredient] { lines.filter { pantry.covering($0) != nil } }

    var body: some View {
        NavigationStack {
            List {
                if !toBuy.isEmpty {
                    Section { ForEach(toBuy) { tick($0) } }
                }
                if !kept.isEmpty {
                    Section {
                        ForEach(kept) { tick($0) }
                    } header: {
                        Text("In your pantry")
                    } footer: {
                        Text("You keep these at home. Tick any you've run out of.")
                    }
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            .navigationTitle("Add to groceries")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark", role: .confirm) { Task { await save() } }
                        .disabled(chosen.isEmpty || saving)
                        .accessibilityIdentifier("add-to-groceries")
                }
            }
            .task {
                await pantry.load()
                if !ready {
                    chosen = Set(toBuy.map(\.id))
                    ready = true
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func tick(_ line: RecipeIngredient) -> some View {
        let on = chosen.contains(line.id)
        return Button {
            if on { chosen.remove(line.id) } else { chosen.insert(line.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                Group {
                    if let quantity = IngredientFormat.quantity(amount: line.amount, unit: line.unit, scale: scale) {
                        Text("\(Text(quantity).bold()) \(line.ingredientName)")
                    } else {
                        Text(line.ingredientName)
                    }
                }
                .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await groceries.add(recipe, scale: scale, only: chosen)
            added()
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
