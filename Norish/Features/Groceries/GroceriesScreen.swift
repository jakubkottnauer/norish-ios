import SwiftUI

struct GroceriesScreen: View {
    @Environment(GroceriesModel.self) private var model
    @Environment(RemindersSync.self) private var reminders
    @State private var showsReminders = false
    @State private var draft = ""
    @State private var editing: Grocery?
    @State private var addProblem: String?
    @FocusState private var adding: Bool

    var body: some View {
        NavigationStack {
            List {
                if case .failed(let message) = model.state {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }

                ForEach(model.openByStore, id: \.store?.id) { group in
                    Section {
                        ForEach(group.items) { item in
                            row(item)
                        }
                        .onDelete { offsets in
                            let items = group.items
                            Task { await model.delete(offsets.map { items[$0] }) }
                        }
                    } header: {
                        if model.openByStore.count > 1 || group.store != nil {
                            Label(group.store?.name ?? String(localized: "Anywhere"),
                                  systemImage: group.store == nil ? "tray" : "storefront")
                        }
                    } footer: {
                        if model.state == .loaded && model.open.isEmpty {
                            Text("Nothing left to buy.")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 24)
                        }
                    }
                }

                if !model.done.isEmpty {
                    Section {
                        ForEach(model.done) { item in row(item) }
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
            .readableWidth()
            .animation(.snappy, value: model.items)
            .navigationTitle("Groceries")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        PantryScreen()
                    } label: {
                        Label("Pantry", systemImage: "cabinet")
                    }
                    .accessibilityIdentifier("pantry")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Tick all", systemImage: "checkmark.circle") {
                        Task { await model.tickAll(model.open) }
                    }
                    .disabled(model.open.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reminders", systemImage: reminders.isEnabled ? "checklist.checked" : "checklist") {
                        showsReminders = true
                    }
                    .accessibilityIdentifier("reminders")
                }
            }
            .sheet(isPresented: $showsReminders) { RemindersSheet() }
            .sheet(item: $editing) { GroceryEditSheet(grocery: $0) }
            .refreshable { await model.load() }
            .overlay {
                if model.state == .loading { ProgressView() }
            }
            .safeAreaInset(edge: .bottom) { addBar }
            .alert("Couldn't add that", isPresented: Binding(get: { addProblem != nil }, set: { if !$0 { addProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(addProblem ?? "")
            }
        }
    }

    private func row(_ item: Grocery) -> some View {
        GroceryRow(item: item, recipe: model.recipeName(for: item), repeats: model.recurrence(of: item)?.repeats) {
            Task { await model.toggle(item) }
        }
        .swipeActions(edge: .leading) {
            Button("Edit", systemImage: "pencil") { editing = item }.tint(.accentColor)
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editing = item }
            Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.delete([item]) } }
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
        .frame(maxWidth: ReadableWidth.standard)
        .padding(.bottom, 8)
    }

    private func add() {
        let text = draft
        draft = ""
        adding = true
        Task {
            do {
                try await model.add(text)
            } catch is CancellationError {
            } catch {
                // Give the text back, unless something else has been typed meanwhile.
                if draft.isEmpty { draft = text }
                addProblem = error.localizedDescription
            }
        }
    }
}

private struct GroceryRow: View {
    let item: Grocery
    let recipe: String?
    var repeats: Repeat?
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
                    if let repeats {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                            Text(repeats.label)
                        }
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
