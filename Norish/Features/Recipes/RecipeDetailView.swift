import SwiftUI

struct RecipeDetailView: View {
    let id: String
    /// The card's data, shown while the full recipe loads so the zoom lands on something.
    let preview: RecipeSummary?

    @Environment(Session.self) private var session
    @Environment(GroceriesModel.self) private var groceries
    @Environment(ChromeState.self) private var chrome
    @Environment(LibraryModel.self) private var library
    @State private var recipe: Recipe?
    @State private var error: String?
    @State private var servings: Int?
    @State private var checked: Set<String> = []
    @State private var cooking = false
    @State private var addedToGroceries = false
    @State private var chromeToken = UUID()

    private var name: String { recipe?.name ?? preview?.name ?? "" }
    private var baseServings: Int { max(recipe?.servings ?? preview?.servings ?? 1, 1) }
    private var scale: Double { Double(servings ?? baseServings) / Double(baseServings) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 120)
            }
        }
        .ignoresSafeArea(edges: .top)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { cookButton }
        // Reads again when someone else edits this recipe.
        .task(id: library.revision(of: id)) { await load() }
        // The recipe gets the whole screen: the tab's root hides the tab bar and accessory.
        .onAppear { chrome.opened(chromeToken) }
        .onDisappear { chrome.closed(chromeToken) }
        .fullScreenCover(isPresented: $cooking) {
            if let recipe { CookModeView(recipe: recipe, scale: scale) }
        }
        .sensoryFeedback(.success, trigger: addedToGroceries)
    }

    // MARK: Hero

    private var heroURL: URL? {
        session.server.flatMap { ServerAddress.resolve(recipe?.heroImage ?? preview?.image, against: $0) }
    }

    private var hero: some View {
        GeometryReader { proxy in
            let pull = max(proxy.frame(in: .scrollView).minY, 0)
            RemoteImage(url: heroURL) {
                RecipePlaceholder(name: name)
            }
            .frame(width: proxy.size.width, height: proxy.size.height + pull)
            .clipped()
            // The photo reaches under the status bar and toolbar, mirrored and blurred where it ends.
            .backgroundExtensionEffect()
            .offset(y: -pull)
        }
        .frame(height: 380)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name)
                .font(.system(size: 34, weight: .bold, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            if let description = recipe?.description ?? preview?.description, !description.isEmpty {
                Text(description)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            facts
                .padding(.top, 4)
        }

        if let recipe {
            ingredients(recipe)
                .padding(.top, 32)
            steps(recipe)
                .padding(.top, 36)
            if let notes = recipe.notes, !notes.isEmpty {
                section("Notes") {
                    Text(notes).font(.body)
                }
                .padding(.top, 36)
            }
            if let source = recipe.url.flatMap(URL.init(string:)) {
                Link(destination: source) {
                    Label(source.host() ?? source.absoluteString, systemImage: "safari")
                        .font(.callout)
                }
                .padding(.top, 28)
            }
        } else if let error {
            ContentUnavailableView {
                Label("Couldn't open this recipe", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Try again") { Task { await load() } }.buttonStyle(.glass)
            }
            .padding(.top, 40)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        }
    }

    private var facts: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if let minutes = recipe?.minutes ?? preview?.minutes, minutes > 0 {
                    FactChip(symbol: "clock", text: DurationFormat.minutes(minutes))
                }
                if let calories = recipe?.calories {
                    FactChip(symbol: "flame", text: "\(calories) kcal")
                }
                Spacer(minLength: 0)
                ServingsStepper(servings: Binding(
                    get: { servings ?? baseServings },
                    set: { servings = $0 }
                ))
            }
        }
    }

    private func ingredients(_ recipe: Recipe) -> some View {
        let sections = RecipeSection.group(recipe.orderedIngredients, heading: \.heading)
        return section("Ingredients") {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(sections) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        if let title = group.title {
                            SectionHeading(title)
                        }
                        ForEach(group.rows) { line in
                            IngredientRow(
                                line: line,
                                scale: scale,
                                isChecked: checked.contains(line.id)
                            ) {
                                withAnimation(.snappy) { checked.formSymmetricDifference([line.id]) }
                            }
                            if line.id != group.rows.last?.id { Divider().padding(.leading, 40) }
                        }
                    }
                }
            }
        }
    }

    private func steps(_ recipe: Recipe) -> some View {
        let sections = RecipeSection.group(recipe.orderedSteps, heading: \.heading)
        // Steps are numbered straight through the recipe; a Heading takes no number.
        let firstNumbers = sections.reduce(into: [Int]()) { starts, group in
            starts.append((starts.last ?? 1) + (starts.isEmpty ? 0 : sections[starts.count - 1].rows.count))
        }
        return section("Method") {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(sections) { group in
                    VStack(alignment: .leading, spacing: 18) {
                        if let title = group.title {
                            SectionHeading(title)
                        }
                        ForEach(Array(group.rows.enumerated()), id: \.offset) { offset, step in
                            StepRow(number: firstNumbers[group.id] + offset, text: step.step)
                        }
                    }
                }
            }
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(.title2, design: .serif).weight(.bold))
            content()
        }
    }

    // MARK: Chrome

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                guard let recipe else { return }
                Task {
                    try? await groceries.add(recipe, scale: scale)
                    addedToGroceries.toggle()
                }
            } label: {
                Image(systemName: "basket")
            }
            .disabled(recipe == nil)
            .accessibilityLabel("Add ingredients to groceries")
        }
        if let url = recipe?.url.flatMap(URL.init(string:)) {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
            }
        }
    }

    private var cookButton: some View {
        Button {
            cooking = true
        } label: {
            Label("Start cooking", systemImage: "frying.pan")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(recipe?.orderedSteps.isEmpty ?? true)
        .padding(.bottom, 8)
        .opacity(recipe == nil ? 0 : 1)
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            error = nil
            recipe = try await api.recipe(id: id)
            #if DEBUG
            if DebugLaunch.cook, recipe?.name == DebugLaunch.recipeName { cooking = true }
            #endif
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Pieces

struct FactChip: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
    }
}

/// Servings as a glass capsule: minus, the count, plus. Amounts below follow it.
struct ServingsStepper: View {
    @Binding var servings: Int

    var body: some View {
        HStack(spacing: 4) {
            Button { servings = max(1, servings - 1) } label: {
                Image(systemName: "minus").frame(width: 28, height: 28)
            }
            .disabled(servings <= 1)
            Label("\(servings)", systemImage: "person.2")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .contentTransition(.numericText(value: Double(servings)))
                .frame(minWidth: 52)
            Button { servings += 1 } label: {
                Image(systemName: "plus").frame(width: 28, height: 28)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .glassEffect(.regular.interactive(), in: .capsule)
        .animation(.snappy, value: servings)
        .sensoryFeedback(.selection, trigger: servings)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Servings")
        .accessibilityValue("\(servings)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: servings += 1
            case .decrement: servings = max(1, servings - 1)
            @unknown default: break
            }
        }
    }
}

/// A Heading row from the recipe ("For the sauce"): the part of the recipe below it.
struct SectionHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.tint)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct IngredientRow: View {
    let line: RecipeIngredient
    let scale: Double
    let isChecked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isChecked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                Group {
                    if let quantity = IngredientFormat.quantity(amount: line.amount, unit: line.unit, scale: scale) {
                        Text("\(Text(quantity).bold()) \(line.ingredientName)")
                    } else {
                        Text(line.ingredientName)
                    }
                }
                .strikethrough(isChecked)
                .foregroundStyle(isChecked ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

struct StepRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(.headline, design: .rounded).monospacedDigit())
                .frame(width: 32, height: 32)
                .glassEffect(.regular.tint(.accentColor.opacity(0.35)), in: .circle)
            Text(text)
                .font(.body)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 5)
        }
    }
}
