import SwiftUI

struct GroceriesScreen: View {
    @Environment(GroceriesModel.self) private var model
    @Environment(RemindersSync.self) private var reminders
    @State private var showsReminders = false
    @State private var draft = ""
    @FocusState private var adding: Bool

    var body: some View {
        NavigationStack {
            List {
                if case .failed(let message) = model.state {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }

                Section {
                    ForEach(model.open) { item in
                        GroceryRow(item: item, recipe: model.recipeName(for: item)) {
                            Task { await model.toggle(item) }
                        }
                    }
                    .onDelete { offsets in
                        let open = model.open
                        Task { await model.delete(offsets.map { open[$0] }) }
                    }
                } footer: {
                    if model.state == .loaded && model.open.isEmpty {
                        Text("Nothing left to buy.")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 24)
                    }
                }

                if !model.done.isEmpty {
                    Section {
                        ForEach(model.done) { item in
                            GroceryRow(item: item, recipe: model.recipeName(for: item)) {
                                Task { await model.toggle(item) }
                            }
                        }
                    } header: {
                        HStack {
                            Text("In the basket")
                            Spacer()
                            Button("Clear", role: .destructive) { Task { await model.clearDone() } }
                                .font(.subheadline)
                                .textCase(nil)
                        }
                    }
                }
            }
            .animation(.snappy, value: model.items)
            .navigationTitle("Groceries")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reminders", systemImage: reminders.isEnabled ? "checklist.checked" : "checklist") {
                        showsReminders = true
                    }
                    .accessibilityIdentifier("reminders")
                }
            }
            .sheet(isPresented: $showsReminders) { RemindersSheet() }
            .refreshable { await model.load() }
            .overlay {
                if model.state == .loading { ProgressView() }
            }
            .safeAreaInset(edge: .bottom) { addBar }
        }
    }

    /// A glass field floating over the list: type an item and return to add it.
    private var addBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus")
                .foregroundStyle(.tint)
                .fontWeight(.semibold)
            TextField("Add an item", text: $draft)
                .focused($adding)
                .submitLabel(.done)
                .onSubmit(add)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func add() {
        let text = draft
        draft = ""
        adding = true
        Task { await model.add(text) }
    }
}

private struct GroceryRow: View {
    let item: Grocery
    let recipe: String?
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 14) {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(item.isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                    if let recipe {
                        Label(recipe, systemImage: "book.pages")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let quantity = item.quantity {
                    Text(quantity)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: item.isDone)
        .accessibilityAddTraits(item.isDone ? .isSelected : [])
    }
}
