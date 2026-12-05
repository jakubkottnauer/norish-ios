import SwiftUI

/// Who shares recipes, groceries and the plan with the user. An admin hands out the join code,
/// removes members and passes the role on; anyone may leave. Without a household, the user
/// starts one or joins with a code.
struct HouseholdScreen: View {
    @Environment(Session.self) private var session
    @Environment(LibraryModel.self) private var library
    @Environment(GroceriesModel.self) private var groceries
    @Environment(PlanModel.self) private var plan
    @Environment(PantryModel.self) private var pantry
    @State private var info: HouseholdInfo?
    @State private var problem: String?
    @State private var working = false
    @State private var code = ""
    @State private var newName = ""
    @State private var leaving = false
    @State private var removing: HouseholdInfo.Member?

    var body: some View {
        Form {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if let info {
                if let household = info.household {
                    members(household, info: info)
                    if info.isAdmin { joinCode(household) }
                    if !household.allergies.isEmpty {
                        Section {
                            Text(household.allergies.joined(separator: ", "))
                        } header: {
                            Text("Allergies")
                        } footer: {
                            Text("Everyone's allergies, from their settings on the web. Recipes with these are flagged.")
                        }
                    }
                    Section {
                        Button("Leave household", role: .destructive) { leaving = true }
                            .disabled(working)
                    } footer: {
                        if info.isAdmin && household.users.count > 1 {
                            Text("Make someone else admin before you leave.")
                        }
                    }
                } else {
                    noHousehold
                }
            }
        }
        .overlay { if info == nil && problem == nil { ProgressView() } }
        .navigationTitle(info?.household?.name ?? String(localized: "Household"))
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Leave your household?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave", role: .destructive) {
                Task { await act(expecting: false) { api, info in try await api.leave(try Self.household(of: info)) } }
            }
        } message: {
            Text("You'll stop sharing groceries, the plan and the pantry with them. You can join again with a new code.")
        }
        .confirmationDialog(
            "Remove \(removing?.displayName ?? "")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { member in
            Button("Remove from household", role: .destructive) {
                Task { await act { api, info in try await api.remove(member, from: try Self.household(of: info)) } }
            }
        } message: { _ in
            Text("They keep their own recipes but stop seeing the household's groceries and plan.")
        }
    }

    private func members(_ household: HouseholdInfo.Household, info: HouseholdInfo) -> some View {
        Section("Members") {
            ForEach(household.users) { member in
                HStack {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Text(member.displayName)
                    if member.id == info.currentUserId {
                        Text("You").foregroundStyle(.secondary)
                    }
                    Spacer()
                    if member.isAdmin {
                        Text("Admin")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.tint.opacity(0.15), in: .capsule)
                            .foregroundStyle(.tint)
                    }
                }
                .accessibilityElement(children: .combine)
                .contextMenu {
                    if info.isAdmin && member.id != info.currentUserId {
                        Button("Make admin", systemImage: "crown") {
                            Task { await act { api, info in try await api.makeAdmin(member, of: try Self.household(of: info)) } }
                        }
                        Button("Remove from household", systemImage: "person.badge.minus", role: .destructive) {
                            removing = member
                        }
                    }
                }
                .swipeActions {
                    if info.isAdmin && member.id != info.currentUserId {
                        Button("Remove", systemImage: "person.badge.minus", role: .destructive) { removing = member }
                    }
                }
            }
        }
    }

    private func joinCode(_ household: HouseholdInfo.Household) -> some View {
        Section {
            if let code = household.joinCode {
                HStack {
                    Text(code)
                        .font(.title2.monospaced().weight(.semibold))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("join-code")
                    Spacer()
                    ShareLink(item: String(localized: "Join my household on Norish with the code \(code)")) {
                        Label("Share", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                    }
                }
                if let expires = household.joinCodeExpiresAt {
                    Text("Expires \(expires, format: .relative(presentation: .named))")
                        .foregroundStyle(.secondary)
                }
                Button("New code", systemImage: "arrow.clockwise") {
                    Task { await act { api, info in try await api.newJoinCode(for: try Self.household(of: info)) } }
                }
                .disabled(working)
            } else {
                Button("Get a join code", systemImage: "person.badge.plus") {
                    Task { await act { api, info in try await api.newJoinCode(for: try Self.household(of: info)) } }
                }
                .disabled(working)
            }
        } header: {
            Text("Invite")
        } footer: {
            Text("Someone joins by entering this code in Norish. A code works for a limited time.")
        }
    }

    @ViewBuilder private var noHousehold: some View {
        Section {
            TextField("Join code", text: $code)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
                .accessibilityIdentifier("household-code")
            Button("Join") {
                let code = code.trimmingCharacters(in: .whitespaces)
                Task { await act(expecting: true) { api, _ in try await api.joinHousehold(code: code) } }
            }
            .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || working)
        } header: {
            Text("Join a household")
        } footer: {
            Text("Ask someone in the household for its code. You'll share groceries, the meal plan and the pantry.")
        }
        Section {
            TextField("Name, like “The Smiths”", text: $newName)
            Button("Start a household") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                Task { await act(expecting: true) { api, _ in try await api.createHousehold(named: name) } }
            }
            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || working)
        } header: {
            Text("Or start one")
        }
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            info = try await api.household()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Runs a change, then reads the household again. Joining, starting or leaving one
    /// (`expecting` whether the user is then in a household) changes whose groceries, plan and
    /// pantry the user sees, so those are read again too. The server's household cache can lag the
    /// change by a moment, so the household is read until it shows it.
    /// The household acted on: a refresh may have taken it away between the button and the call.
    private static func household(of info: HouseholdInfo) throws -> HouseholdInfo.Household {
        guard let household = info.household else {
            throw APIError.transport(String(localized: "You're no longer in a household."))
        }
        return household
    }

    private func act(
        expecting inHousehold: Bool? = nil, _ change: (NorishAPI, HouseholdInfo) async throws -> Void
    ) async {
        guard let api = session.api, let current = info else { return }
        working = true
        defer { working = false }
        var failure: String?
        do {
            try await change(api, current)
            code = ""
            newName = ""
        } catch {
            failure = error.localizedDescription
        }
        await load()
        // Reading the household clears the last problem; a refused change must stay on screen.
        if let failure {
            problem = failure
            return
        }
        guard let inHousehold else { return }
        var tries = 0
        while (info?.household != nil) != inHousehold && tries < 5 {
            tries += 1
            try? await Task.sleep(for: .milliseconds(400))
            await load()
        }
        // The old household's recipes leave Spotlight; the library's reload indexes the new one's.
        RecipeSpotlight.clear()
        async let a: Void = library.load()
        async let b: Void = groceries.load()
        async let c: Void = plan.loadWeek()
        async let d: Void = pantry.load()
        _ = await (a, b, c, d)
    }
}
