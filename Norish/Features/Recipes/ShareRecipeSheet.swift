import SwiftUI

/// Makes a link that shows the recipe to friends without a Norish account, and lists the links
/// already made so they can be switched off.
struct ShareRecipeSheet: View {
    let recipe: Recipe

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var lifetime = RecipeShare.Lifetime.forever
    @State private var link: URL?
    @State private var creating = false
    @State private var copied = false
    @State private var shares: [RecipeShare] = []
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let link {
                        made(link)
                    } else {
                        Picker("Link works for", selection: $lifetime) {
                            ForEach(RecipeShare.Lifetime.allCases) { Text($0.title).tag($0) }
                        }
                        Button(action: create) {
                            HStack {
                                Spacer()
                                if creating { ProgressView() } else { Text("Create link").font(.headline) }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(creating)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 0, trailing: 0))
                        .accessibilityIdentifier("share-create")
                    }
                } footer: {
                    Text("Anyone with the link can see the recipe, its photos and steps, without signing in. They can't change it or see the rest of your library.")
                }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }

                if !shares.isEmpty {
                    Section {
                        ForEach(shares) { share in
                            ShareRow(share: share)
                                .swipeActions {
                                    Button("Delete", systemImage: "trash", role: .destructive) {
                                        act { try await $0.delete(share) }
                                    }
                                    if share.status == .active {
                                        Button("Turn off", systemImage: "xmark.circle") {
                                            act { try await $0.revoke(share) }
                                        }
                                        .tint(.orange)
                                    } else if share.status == .revoked {
                                        Button("Turn on", systemImage: "link") {
                                            act { try await $0.reactivate(share) }
                                        }
                                        .tint(.green)
                                    }
                                }
                        }
                    } header: {
                        Text("Links you've made")
                    } footer: {
                        Text("Swipe a link to turn it off. Norish keeps no copy of the address, so make a new link to send it again.")
                    }
                }
            }
            .navigationTitle("Share with friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
            .task { await loadShares() }
        }
        .presentationDetents([.medium, .large])
    }

    private func made(_ link: URL) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label {
                Text(link.absoluteString)
                    .font(.callout.monospaced())
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            } icon: {
                Image(systemName: "link").foregroundStyle(.tint)
            }
            .accessibilityIdentifier("share-link")
            HStack(spacing: 12) {
                ShareLink(item: link, subject: Text(recipe.name), message: Text(recipe.name)) {
                    Label("Send", systemImage: "square.and.arrow.up")
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                Button {
                    UIPasteboard.general.url = link
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glass)
            }
            .controlSize(.large)
        }
        .padding(.vertical, 6)
    }

    private func create() {
        guard let api = session.api else { return }
        creating = true
        problem = nil
        Task {
            defer { creating = false }
            do {
                let url = try await api.createShareLink(for: recipe.id, lasting: lifetime)
                withAnimation(.snappy) { link = url }
                await loadShares()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func act(_ change: @escaping (NorishAPI) async throws -> Void) {
        guard let api = session.api else { return }
        Task {
            do {
                try await change(api)
            } catch {
                problem = error.localizedDescription
            }
            await loadShares()
        }
    }

    private func loadShares() async {
        guard let api = session.api else { return }
        if let list = try? await api.shareLinks(of: recipe.id) {
            withAnimation(.snappy) { shares = list.sorted { $0.createdAt > $1.createdAt } }
        }
    }
}

private struct ShareRow: View {
    let share: RecipeShare

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("Made \(share.createdAt, format: .dateTime.day().month().year())")
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch share.status {
        case .active: "link"
        case .expired: "clock.badge.xmark"
        case .revoked: "xmark.circle"
        }
    }

    private var color: Color {
        switch share.status {
        case .active: .green
        case .expired, .revoked: .gray
        }
    }

    private var detail: String {
        let opened = share.lastAccessedAt.map {
            String(localized: "opened \($0.formatted(.relative(presentation: .named)))")
        }
        let state: String = switch share.status {
        case .revoked: String(localized: "Turned off")
        case .expired: String(localized: "Expired")
        case .active:
            share.expiresAt.map { String(localized: "Works until \($0.formatted(date: .abbreviated, time: .omitted))") }
                ?? String(localized: "Works until you turn it off")
        }
        return [state, opened].compactMap { $0 }.joined(separator: " · ")
    }
}
