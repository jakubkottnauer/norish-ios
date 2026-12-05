import SwiftUI

/// Edits one line: its text ("2 kg potatoes"), the store it's bought at and whether it repeats.
struct GroceryEditSheet: View {
    let grocery: Grocery

    @Environment(GroceriesModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var raw = ""
    @State private var storeId: String?
    @State private var repeats: Repeat?
    @State private var saving = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("2 kg potatoes", text: $raw)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .accessibilityIdentifier("grocery-edit-text")
                } footer: {
                    Text("Write an amount and unit before the name, and Norish reads them out.")
                }
                if !model.stores.isEmpty {
                    Picker("Store", selection: $storeId) {
                        Text("No store").tag(String?.none)
                        ForEach(model.stores) { Text($0.name).tag(String?.some($0.id)) }
                    }
                }
                Section {
                    Picker("Repeat", selection: $repeats) {
                        Text("Never").tag(Repeat?.none)
                        ForEach(choices, id: \.self) { Text($0.label).tag(Repeat?.some($0)) }
                    }
                } footer: {
                    Text("A repeating item comes back on the list on its schedule after you tick it off.")
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            .navigationTitle("Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm, action: save)
                        .disabled(saving || raw.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                raw = grocery.raw
                storeId = grocery.storeId
                repeats = model.recurrence(of: grocery)?.repeats
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The offered schedules, plus this line's own when it's an unusual one.
    private var choices: [Repeat] {
        var all = Repeat.choices
        if let own = model.recurrence(of: grocery)?.repeats, !all.contains(own) { all.append(own) }
        return all
    }

    private func save() {
        // Return reaches here too, past the disabled button: twice would make two repeating items.
        guard !saving, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        saving = true
        Task {
            do {
                try await model.save(grocery, raw: raw, storeId: storeId, repeats: repeats)
                dismiss()
            } catch {
                problem = error.localizedDescription
                saving = false
            }
        }
    }
}
