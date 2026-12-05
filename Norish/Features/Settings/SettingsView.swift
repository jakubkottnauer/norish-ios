import SwiftUI

struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var me: NorishAPI.Me.User?
    @State private var version: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        RemoteImage(url: session.server.flatMap { ServerAddress.resolve(me?.image, against: $0) }, maxPixelSize: 180) {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .foregroundStyle(.tint)
                        }
                        .frame(width: 54, height: 54)
                        .clipShape(.circle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(me?.name?.isEmpty == false ? me!.name! : String(localized: "Signed in"))
                                .font(.headline)
                            if let email = me?.email { Text(email).foregroundStyle(.secondary) }
                        }
                    }
                }

                Section {
                    NavigationLink {
                        HouseholdScreen()
                    } label: {
                        Label("Household", systemImage: "house")
                    }
                    .accessibilityIdentifier("household")
                }

                Section("Server") {
                    LabeledContent("Address", value: session.server?.host() ?? "")
                    if let version { LabeledContent("Version", value: version) }
                    LabeledContent("Signed in with") {
                        switch session.credential {
                        case .apiKey: Text("API key")
                        default: Text("Password")
                        }
                    }
                    if let server = session.server {
                        Link(destination: server) { Label("Open Norish on the web", systemImage: "safari") }
                    }
                }

                Section {
                    Button("Sign out", role: .destructive) {
                        dismiss()
                        session.signOut()
                    }
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
            .task {
                me = try? await session.api?.me()
                if let server = session.server { version = try? await AuthAPI(server: server).health().version }
            }
        }
    }
}
