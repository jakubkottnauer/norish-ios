import SwiftUI

/// What a recipe edit sends: only the fields the editor changes. Lists replace the stored ones;
/// tags, categories, pictures and videos are left alone by leaving them out.
struct RecipeEdit: Encodable, Sendable {
    struct Ingredient: Encodable, Sendable {
        let id: String?
        let version: Int?
        let ingredientName: String
        let ingredientId: String?
        let amount: Double?
        let unit: String?
        let order: Int
        let systemUsed: MeasurementSystem

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(id, forKey: .id)
            try c.encodeIfPresent(version, forKey: .version)
            try c.encode(ingredientName, forKey: .ingredientName)
            try c.encode(ingredientId, forKey: .ingredientId)
            try c.encode(amount, forKey: .amount)
            try c.encode(unit, forKey: .unit)
            try c.encode(order, forKey: .order)
            try c.encode(systemUsed, forKey: .systemUsed)
        }
        enum CodingKeys: String, CodingKey { case id, version, ingredientName, ingredientId, amount, unit, order, systemUsed }
    }

    struct StepLine: Encodable, Sendable {
        let step: String
        let order: Int
        let systemUsed: MeasurementSystem
        let version: Int?
        let images: [Step.StepImage]
        let stepIngredients: [Step.StepIngredient]
    }

    let name: String
    let description: String?
    let notes: String?
    let servings: Int
    let prepMinutes: Int?
    let cookMinutes: Int?
    let totalMinutes: Int?
    let systemUsed: MeasurementSystem
    let recipeIngredients: [Ingredient]
    let steps: [StepLine]

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(description, forKey: .description)
        try c.encode(notes, forKey: .notes)
        try c.encode(servings, forKey: .servings)
        try c.encode(prepMinutes, forKey: .prepMinutes)
        try c.encode(cookMinutes, forKey: .cookMinutes)
        try c.encode(totalMinutes, forKey: .totalMinutes)
        try c.encode(systemUsed, forKey: .systemUsed)
        try c.encode(recipeIngredients, forKey: .recipeIngredients)
        try c.encode(steps, forKey: .steps)
    }
    enum CodingKeys: String, CodingKey {
        case name, description, notes, servings, prepMinutes, cookMinutes, totalMinutes, systemUsed, recipeIngredients, steps
    }
}

/// A recipe as the editor holds it: plain text the user changes, plus what each line was.
struct RecipeDraft: Equatable {
    struct Line: Identifiable, Equatable {
        let id = UUID()
        var text: String
        /// The ingredient or step this line started as; nil for a line the user added.
        var original: Int?

        init(text: String, original: Int? = nil) {
            self.text = text
            self.original = original
        }

        // Two drafts read the same when their lines do; the ids only tell rows apart on screen.
        static func == (a: Line, b: Line) -> Bool { a.text == b.text && a.original == b.original }
    }

    var name: String
    var description: String
    var notes: String
    var servings: Int
    var prepMinutes: Int?
    var cookMinutes: Int?
    var totalMinutes: Int?
    var ingredients: [Line]
    var steps: [Line]

    let system: MeasurementSystem
    private let sourceIngredients: [RecipeIngredient]
    private let sourceSteps: [Step]

    init(_ recipe: Recipe) {
        name = recipe.name
        description = recipe.description ?? ""
        notes = recipe.notes ?? ""
        servings = recipe.servings ?? 1
        prepMinutes = recipe.prepMinutes
        cookMinutes = recipe.cookMinutes
        totalMinutes = recipe.totalMinutes
        system = recipe.systemUsed ?? .metric
        sourceIngredients = recipe.orderedIngredients
        sourceSteps = recipe.orderedSteps
        ingredients = sourceIngredients.enumerated().map { Line(text: Self.text(of: $1), original: $0) }
        steps = sourceSteps.enumerated().map { Line(text: $1.step, original: $0) }
    }

    /// An ingredient line as it reads: "200 g spaghetti".
    static func text(of ingredient: RecipeIngredient) -> String {
        var parts: [String] = []
        if let amount = ingredient.amount {
            // Decimals rather than ½: the line is read back as typed when it changes.
            parts.append(amount.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))))
        }
        if let unit = IngredientFormat.unit(ingredient.unit, amount: ingredient.amount ?? 1) { parts.append(unit) }
        parts.append(ingredient.ingredientName)
        return parts.joined(separator: " ")
    }

    var problem: LocalizedStringKey? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the recipe a name." }
        if keptIngredients.isEmpty { return "Add at least one ingredient." }
        if keptSteps.isEmpty { return "Add at least one step." }
        return nil
    }

    private var keptIngredients: [Line] { ingredients.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }
    private var keptSteps: [Line] { steps.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }

    var edit: RecipeEdit {
        let kept = keptIngredients
        // A step points at ingredient lines by their order; follow each line to its new place.
        var renumbered: [Double: Int] = [:]
        for (index, line) in kept.enumerated() {
            if let original = line.original { renumbered[sourceIngredients[original].order] = index }
        }

        let ingredientEdits = kept.enumerated().map { index, line -> RecipeEdit.Ingredient in
            let text = line.text.trimmingCharacters(in: .whitespaces)
            if let original = line.original, Self.text(of: sourceIngredients[original]) == text {
                let source = sourceIngredients[original]
                return .init(id: source.id, version: source.version, ingredientName: source.ingredientName,
                             ingredientId: source.ingredientId, amount: source.amount, unit: source.unit,
                             order: index, systemUsed: source.systemUsed ?? system)
            }
            let source = line.original.map { sourceIngredients[$0] }
            if HeadingLine.text(text) != nil {
                return .init(id: source?.id, version: source?.version, ingredientName: text, ingredientId: nil,
                             amount: nil, unit: nil, order: index, systemUsed: system)
            }
            let parsed = GroceryText(text, isUnit: UnitTable.shared.isUnit)
            return .init(id: source?.id, version: source?.version, ingredientName: parsed.name, ingredientId: nil,
                         amount: parsed.amount, unit: parsed.unit, order: index, systemUsed: system)
        }

        let stepEdits = keptSteps.enumerated().map { index, line -> RecipeEdit.StepLine in
            let source = line.original.map { sourceSteps[$0] }
            let references = (source?.stepIngredients ?? []).compactMap { reference -> Step.StepIngredient? in
                guard let to = renumbered[reference.ingredientOrder] else { return nil }
                var moved = reference
                moved.ingredientOrder = Double(to)
                return moved
            }
            return .init(step: line.text.trimmingCharacters(in: .whitespacesAndNewlines), order: index,
                         systemUsed: source?.systemUsed ?? system, version: source?.version,
                         images: source?.images ?? [], stepIngredients: references)
        }

        func blank(_ text: String) -> String? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return RecipeEdit(
            name: name.trimmingCharacters(in: .whitespaces), description: blank(description), notes: blank(notes),
            servings: max(1, servings), prepMinutes: prepMinutes, cookMinutes: cookMinutes, totalMinutes: totalMinutes,
            systemUsed: system, recipeIngredients: ingredientEdits, steps: stepEdits
        )
    }
}

/// Edits a recipe's text: name, description, times, servings, ingredients, steps and notes.
struct RecipeEditorSheet: View {
    let recipe: Recipe
    let saved: () async -> Void

    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RecipeDraft
    @State private var saving = false
    @State private var problem: String?
    @State private var confirmingDiscard = false
    @FocusState private var focused: UUID?
    @FocusState private var minutesFocus: String?

    /// The recipe as it was when editing began. The sheet's `recipe` follows the screen, which
    /// reads the recipe again when someone else saves it; saving the draft against that newer
    /// version would quietly overwrite their change instead of reporting it.
    @State private var base: Recipe
    /// The draft as it started, made once rather than on every keystroke.
    @State private var original: RecipeDraft

    init(recipe: Recipe, saved: @escaping () async -> Void) {
        self.recipe = recipe
        self.saved = saved
        let draft = RecipeDraft(recipe)
        _draft = State(initialValue: draft)
        _base = State(initialValue: recipe)
        _original = State(initialValue: draft)
    }

    private var changed: Bool { draft != original }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name, axis: .vertical)
                        .font(.headline)
                    TextField("Description", text: $draft.description, axis: .vertical)
                        .lineLimit(2...6)
                }

                Section("Time and servings") {
                    Stepper(value: $draft.servings, in: 1...100) {
                        LabeledContent("Servings", value: "\(draft.servings)")
                    }
                    minutesRow("Prep", id: "prep", value: $draft.prepMinutes)
                    minutesRow("Cook", id: "cook", value: $draft.cookMinutes)
                    minutesRow("Total", id: "total", value: $draft.totalMinutes)
                }

                Section {
                    ForEach($draft.ingredients) { $line in
                        TextField("200 g flour", text: $line.text, axis: .vertical)
                            .focused($focused, equals: line.id)
                    }
                    .onDelete { draft.ingredients.remove(atOffsets: $0) }
                    .onMove { draft.ingredients.move(fromOffsets: $0, toOffset: $1) }
                    Button("Add ingredient", systemImage: "plus") { add(to: \.ingredients) }
                } header: {
                    Text("Ingredients")
                } footer: {
                    Text("One per line, amount first. Start a line with # to make a heading, like “# For the sauce”.")
                }

                Section("Steps") {
                    ForEach($draft.steps) { $line in
                        TextField("What to do", text: $line.text, axis: .vertical)
                            .focused($focused, equals: line.id)
                    }
                    .onDelete { draft.steps.remove(atOffsets: $0) }
                    .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }
                    Button("Add step", systemImage: "plus") { add(to: \.steps) }
                }

                Section("Notes") {
                    TextField("Tips, swaps, what you'd change next time", text: $draft.notes, axis: .vertical)
                        .lineLimit(3...10)
                }

                if let problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) {
                        if changed { confirmingDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard) {
                        Button("Discard changes", role: .destructive) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save", systemImage: "checkmark", role: .confirm) { Task { await save() } }
                            .disabled(!changed || draft.problem != nil)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if changed, let message = draft.problem {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.bottom, 8)
                }
            }
            .interactiveDismissDisabled(changed)
        }
    }

    /// A minutes field; the whole row focuses it, not only the narrow number.
    private func minutesRow(_ title: LocalizedStringKey, id: String, value: Binding<Int?>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("–", value: value, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .focused($minutesFocus, equals: id)
                    .accessibilityIdentifier("minutes-\(id)")
                Text("min").foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
        .onTapGesture { minutesFocus = id }
    }

    private func add(to list: WritableKeyPath<RecipeDraft, [RecipeDraft.Line]>) {
        let line = RecipeDraft.Line(text: "")
        draft[keyPath: list].append(line)
        focused = line.id
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let stale = try await library.api.update(base, with: draft.edit)
            if stale {
                problem = String(localized: "Someone else changed this recipe while you were editing. Close the editor to see their version, then edit again.")
                return
            }
            await saved()
            await library.load()
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
