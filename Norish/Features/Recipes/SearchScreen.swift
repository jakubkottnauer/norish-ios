import SwiftUI

/// The tab bar's Search tab: recipes by title and ingredients, searched on the server as you type.
struct SearchScreen: View {
    @Environment(Session.self) private var session
    @State private var query = ""
    @State private var results: [RecipeSummary] = []
    /// The search `results` answer; while it differs from what is typed, a search is under way.
    @State private var resultsFor = ""
    @State private var nextCursor: Int?
    @State private var failure: String?

    private var text: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            List(results) { recipe in
                NavigationLink(value: RecipeLink(id: recipe.id)) {
                    HStack(spacing: 12) {
                        RemoteImage(url: session.server.flatMap { ServerAddress.resolve(recipe.image, against: $0) }, maxPixelSize: 160) {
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
                .task { await loadMore(after: recipe) }
            }
            .overlay {
                if text.isEmpty {
                    ContentUnavailableView("Search recipes", systemImage: "magnifyingglass",
                                           description: Text("Find a recipe by its name or an ingredient."))
                } else if let failure {
                    ContentUnavailableView("Couldn't search", systemImage: "exclamationmark.triangle", description: Text(failure))
                } else if resultsFor == text, results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if resultsFor != text, results.isEmpty {
                    ProgressView()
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
        let text = self.text
        guard !text.isEmpty, let api = session.api else {
            results = []
            resultsFor = ""
            failure = nil
            return
        }
        // Back from a recipe, the results are still the ones for this search.
        guard text != resultsFor else { return }
        // Wait for a pause in typing before asking the server.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        do {
            let page = try await api.recipes(search: text)
            guard !Task.isCancelled else { return }
            results = page.recipes
            nextCursor = page.nextCursor
            resultsFor = text
            failure = nil
        } catch is CancellationError {
        } catch {
            results = []
            resultsFor = ""
            failure = error.localizedDescription
        }
    }

    /// The next page of matches, once the last row comes into view.
    private func loadMore(after recipe: RecipeSummary) async {
        let text = resultsFor
        guard recipe.id == results.last?.id, let cursor = nextCursor, let api = session.api,
              let page = try? await api.recipes(search: text, cursor: cursor),
              text == resultsFor, cursor == nextCursor else { return }
        let held = Set(results.map(\.id))
        results += page.recipes.filter { !held.contains($0.id) }
        nextCursor = page.nextCursor
    }
}
