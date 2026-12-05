import SwiftUI

/// The tab bar's Search tab: recipes by title and ingredients, searched on the server as you type.
struct SearchScreen: View {
    @Environment(Session.self) private var session
    @State private var query = ""
    @State private var results: [RecipeSummary] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List(results) { recipe in
                NavigationLink(value: RecipeLink(id: recipe.id)) {
                    HStack(spacing: 12) {
                        RemoteImage(url: session.server.flatMap { ServerAddress.resolve(recipe.image, against: $0) }) {
                            RecipePlaceholder(name: recipe.name)
                        }
                        .frame(width: 52, height: 52)
                        .clipShape(.rect(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recipe.name).font(.headline)
                            if let minutes = recipe.minutes, minutes > 0 {
                                Text(DurationFormat.minutes(minutes)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .overlay {
                if !query.isEmpty, results.isEmpty, !searching {
                    ContentUnavailableView.search(text: query)
                } else if query.isEmpty {
                    ContentUnavailableView("Search recipes", systemImage: "magnifyingglass",
                                           description: Text("Find a recipe by its name or an ingredient."))
                }
            }
            .navigationTitle("Search")
            .tabRoot()
            .searchable(text: $query, prompt: "Recipes and ingredients")
            .task(id: query) { await search() }
            .navigationDestination(for: RecipeLink.self) { RecipeDetailView(id: $0.id, preview: nil) }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let api = session.api else { results = []; return }
        searching = true
        defer { searching = false }
        // Wait for a pause in typing before asking the server.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        if let page = try? await api.recipes(search: text) {
            results = page.recipes
        }
    }
}
