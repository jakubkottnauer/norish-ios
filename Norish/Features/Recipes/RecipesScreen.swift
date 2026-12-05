import SwiftUI

struct RecipesScreen: View {
    @Environment(LibraryModel.self) private var library
    @Environment(Session.self) private var session
    @Namespace private var zoom
    @State private var showingSettings = false
    @State private var showingImport = false
    @State private var path = NavigationPath()

    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 260), spacing: 16, alignment: .top)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                ImportJobsList { path.append(RecipeLink(id: $0)) }
                switch library.state {
                case .failed(let message) where library.recipes.isEmpty:
                    ContentUnavailableView {
                        Label("Couldn't load recipes", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try again") { Task { await library.load() } }
                            .buttonStyle(.glass)
                    }
                    .padding(.top, 80)
                case .loaded where library.recipes.isEmpty:
                    ContentUnavailableView(
                        "No recipes yet",
                        systemImage: "book.pages",
                        description: Text("Recipes you import or write in Norish show up here.")
                    )
                    .padding(.top, 80)
                default:
                    grid
                }
            }
            .navigationTitle("Recipes")
            .tabRoot()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Import a recipe", systemImage: "plus") { showingImport = true }
                        .accessibilityIdentifier("import")
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .accessibilityLabel("Account")
                }
            }
            .refreshable { await library.load() }
            .task {
                if library.state == .idle { await library.load() }
                #if DEBUG
                if path.isEmpty, let name = DebugLaunch.recipeName,
                   let recipe = library.recipes.first(where: { $0.name == name }) {
                    path.append(recipe)
                }
                #endif
            }
            .navigationDestination(for: RecipeSummary.self) { recipe in
                RecipeDetailView(id: recipe.id, preview: recipe)
                    .navigationTransition(.zoom(sourceID: recipe.id, in: zoom))
            }
            .navigationDestination(for: RecipeLink.self) { link in
                RecipeDetailView(id: link.id, preview: nil)
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(isPresented: $showingImport) { ImportSheet() }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 22) {
            if library.state == .loading {
                ForEach(0..<6, id: \.self) { _ in RecipeCard.Skeleton() }
            }
            ForEach(library.recipes) { recipe in
                NavigationLink(value: recipe) {
                    RecipeCard(recipe: recipe)
                        .matchedTransitionSource(id: recipe.id, in: zoom) { $0.clipShape(.rect(cornerRadius: 24)) }
                }
                .buttonStyle(.plain)
                .task { await library.loadMore(after: recipe) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
    }
}

/// Opens a recipe known only by id (from the plan or a grocery line).
struct RecipeLink: Hashable {
    let id: String
}

struct RecipeCard: View {
    let recipe: RecipeSummary
    @Environment(Session.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(4 / 5, contentMode: .fit)
                .overlay {
                    RemoteImage(url: session.server.flatMap { ServerAddress.resolve(recipe.image, against: $0) }) {
                        RecipePlaceholder(name: recipe.name)
                    }
                }
                .clipShape(.rect(cornerRadius: 24))
                .overlay(alignment: .bottomLeading) {
                    if let minutes = recipe.minutes, minutes > 0 {
                        Label(DurationFormat.minutes(minutes), systemImage: "clock")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .glassEffect(.regular, in: .capsule)
                            .padding(10)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.name)
                    .font(.system(.headline, design: .serif))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let tag = recipe.tags.first {
                    Text(tag.name.capitalized)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    struct Skeleton: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 24).fill(.quaternary).aspectRatio(4 / 5, contentMode: .fit)
                RoundedRectangle(cornerRadius: 6).fill(.quaternary).frame(width: 120, height: 14)
            }
            .redacted(reason: .placeholder)
        }
    }
}
