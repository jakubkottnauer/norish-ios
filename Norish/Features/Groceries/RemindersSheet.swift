import SwiftUI

/// Turns the Reminders sync on or off and picks its list.
struct RemindersSheet: View {
    @Environment(RemindersSync.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Sync with Reminders", isOn: Binding(
                        get: { sync.isEnabled },
                        set: { on in
                            if on { Task { await sync.enable() } } else { sync.disable() }
                        }
                    ))
                    .accessibilityIdentifier("reminders-toggle")
                } footer: {
                    Text("Your grocery list and a list in Reminders stay the same: add or tick off items with Siri, your Apple Watch or the Reminders app, and they change here too, for everyone in your household.")
                }

                if sync.status == .denied {
                    Section {
                        Label("Norish isn't allowed to use Reminders.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                }

                if sync.isEnabled && sync.hasAccess {
                    Section {
                        Picker("List", selection: Binding(
                            get: { sync.listID ?? "" },
                            set: { sync.choose($0) }
                        )) {
                            if sync.listID == nil { Text("Choose a list").tag("") }
                            ForEach(sync.lists) { list in
                                Text(list.title).tag(list.id)
                            }
                        }
                        .accessibilityIdentifier("reminders-list")
                        if !sync.lists.contains(where: { ReminderListMatcher.score($0.title) > 0 }) {
                            Button("New List “Groceries”", systemImage: "plus") {
                                sync.createList(named: String(localized: "Groceries"))
                            }
                        }
                    } header: {
                        Text("Reminders list")
                    } footer: {
                        Text("Norish picks a list named like “Shopping list” or “Groceries” by itself. Items already in the list are added to your groceries.")
                    }

                    Section { statusRow }
                }
            }
            .navigationTitle("Reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
            .onAppear { sync.loadLists() }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var statusRow: some View {
        switch sync.status {
        case .syncing:
            Label { Text("Syncing…") } icon: { ProgressView() }
        case .synced(let date):
            Label {
                Text("Synced \(date, format: .relative(presentation: .named))")
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .noList:
            Label("Choose a list to sync with.", systemImage: "list.bullet")
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case .off, .denied:
            EmptyView()
        }
    }
}
