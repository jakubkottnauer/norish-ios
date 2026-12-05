import SwiftUI

/// The foods the household keeps at home. One field both narrows them and adds a new one;
/// a kept food that runs out goes on the list with one tap, and stays kept.
struct PantryScreen: View {
    @Environment(PantryModel.self) private var pantry
    @Environment(GroceriesModel.self) private var groceries
    @State private var draft = ""
    @State private var problem: String?
    @State private var putOnList = 0
    /// Foods being put on the list: a second tap before the list reloads would add them twice.
    @State private var putting: Set<String> = []
    @FocusState private var typing: Bool

    private var typed: String { draft.trimmingCharacters(in: .whitespaces) }

    /// The kept foods matching what is typed, by their folded names (worked out once per food).
    private func shown(matching query: String) -> [PantryItem] {
        guard !query.isEmpty else { return pantry.sorted }
        return pantry.sorted.filter { $0.names.contains { $0.contains(query) } }
    }

    /// Typed text that isn't already a kept food's name can be added.
    private func canAdd(_ query: String) -> Bool {
        !query.isEmpty && !pantry.items.contains { $0.names.contains(query) }
    }

    /// What the open grocery lines are, to tell at a glance which kept foods are on the list:
    /// the same food, or, for a line the server hasn't read yet, the same name.
    private var onTheList: (foods: Set<String>, names: Set<String>) {
        var foods: Set<String> = []
        var names: Set<String> = []
        for grocery in groceries.open {
            if let food = grocery.ingredientId {
                foods.insert(food)
            } else if let name = grocery.name.map(FoodName.fold), !name.isEmpty {
                names.insert(name)
            }
        }
        return (foods, names)
    }

    var body: some View {
        let query = FoodName.fold(typed)
        let shown = shown(matching: query)
        let listed = onTheList
        List {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if case .failed(let message) = pantry.state {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }

            Section {
                ForEach(shown) { item in
                    row(item, onList: listed.foods.contains(item.ingredientId) || !item.names.isDisjoint(with: listed.names))
                }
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
                query.isEmpty || FoodName.fold(suggestion.displayName).contains(query)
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

    private func row(_ item: PantryItem, onList: Bool) -> some View {
        HStack {
            Text(item.displayName)
            Spacer()
            if onList {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                    Text("On the list")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            } else {
                Button("Put on the list", systemImage: "cart.badge.plus") {
                    guard putting.insert(item.id).inserted else { return }
                    Task {
                        await run {
                            _ = try await groceries.create(named: item.displayName)
                            await groceries.load()
                            putOnList += 1
                        }
                        putting.remove(item.id)
                    }
                }
                .disabled(putting.contains(item.id))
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
            if canAdd(FoodName.fold(typed)) {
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
        guard canAdd(FoodName.fold(typed)) else { return }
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

    /// The recipe's lines (not its headings), split once per update into those to buy and those
    /// the pantry covers.
    private var split: (toBuy: [RecipeIngredient], kept: [RecipeIngredient]) {
        let lines = recipe.orderedIngredients.filter { $0.heading == nil }
        var toBuy: [RecipeIngredient] = []
        var kept: [RecipeIngredient] = []
        for line in lines {
            if pantry.covering(line) == nil { toBuy.append(line) } else { kept.append(line) }
        }
        return (toBuy, kept)
    }

    var body: some View {
        let (toBuy, kept) = split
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
                    // Keep anything ticked while the pantry loaded.
                    chosen.formUnion(split.toBuy.map(\.id))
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
