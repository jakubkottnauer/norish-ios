import SwiftUI

/// Where cookbooks open from: the list of them, or one of them.
enum CookbookRoute: Hashable {
    case all
    case one(Cookbook)
}

/// Every cookbook the user can see, as covers.
struct CookbooksScreen: View {
    @Environment(LibraryModel.self) private var library
    @State private var cookbooks: [Cookbook]?
    @State private var problem: String?
    @State private var naming: CookbookNaming?
    @State private var deleting: Cookbook?
    /// What a delete couldn't do, once the list is showing.
    @State private var failure: String?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            if let cookbooks, cookbooks.isEmpty {
                ContentUnavailableView {
                    Label("No cookbooks yet", systemImage: "books.vertical")
                } description: {
                    Text("Gather recipes into cookbooks: weeknight dinners, a holiday menu, Grandma's baking.")
                } actions: {
                    Button("New cookbook") { naming = .new }
                        .buttonStyle(.glassProminent)
                }
                .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(cookbooks ?? []) { cookbook in
                        NavigationLink(value: CookbookRoute.one(cookbook)) {
                            CookbookCard(cookbook: cookbook)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { naming = .rename(cookbook) }
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = cookbook }
                        }
                    }
                }
                .padding(16)
            }
        }
        .overlay {
            if cookbooks == nil {
                if let problem {
                    ContentUnavailableView("Couldn't load cookbooks", systemImage: "exclamationmark.triangle", description: Text(problem))
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Cookbooks")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New cookbook", systemImage: "plus") { naming = .new }
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .cookbookNaming($naming) { await load() }
        .confirmationDialog(
            "Delete “\(deleting?.title ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { cookbook in
            Button("Delete cookbook", role: .destructive) {
                Task {
                    do { try await library.api.delete(cookbook) } catch { failure = error.localizedDescription }
                    await load()
                }
            }
        } message: { _ in
            Text("The recipes in it stay in your library.")
        }
        .problemAlert($failure)
    }

    private func load() async {
        do {
            cookbooks = try await library.api.cookbooks()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// A cookbook's cover: its own picture, or up to four of its recipes' photos.
struct CookbookCard: View {
    let cookbook: Cookbook
    @Environment(Session.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { cover }
                .clipShape(.rect(cornerRadius: 24))
                .overlay(alignment: .bottomLeading) {
                    Label("\(cookbook.memberCount)", systemImage: "fork.knife")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                        .padding(10)
                        .accessibilityLabel("^[\(cookbook.memberCount) recipe](inflect: true)")
                }
            Text(cookbook.title)
                .font(.system(.headline, design: .serif).weight(.regular))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 4)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var cover: some View {
        let images = cookbook.image.map { [$0] } ?? Array(cookbook.coverImages.prefix(4))
        switch images.count {
        case 0:
            RecipePlaceholder(name: cookbook.title)
        case 1, 2, 3:
            photo(images[0])
        default:
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow { photo(images[0]); photo(images[1]) }
                GridRow { photo(images[2]); photo(images[3]) }
            }
        }
    }

    private func photo(_ path: String) -> some View {
        Color.clear
            .overlay {
                RemoteImage(url: session.server.flatMap { ServerAddress.resolve(path, against: $0) }, maxPixelSize: 480) {
                    Color.secondary.opacity(0.2)
                }
            }
            .clipped()
    }
}

/// One cookbook's recipes.
struct CookbookScreen: View {
    let cookbook: Cookbook
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var recipes: [RecipeSummary]?
    @State private var total = 0
    @State private var problem: String?
    @State private var naming: CookbookNaming?
    /// The cookbook as it is now: a rename moves its title and version on.
    @State private var current: Cookbook?
    @State private var failure: String?

    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 260), spacing: 16, alignment: .top)]

    var body: some View {
        ScrollView {
            if let recipes, recipes.isEmpty {
                ContentUnavailableView {
                    Label("Nothing in here yet", systemImage: "book.closed")
                } description: {
                    Text("Open a recipe and choose Add to cookbook from its menu.")
                }
                .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(recipes ?? []) { recipe in
                        NavigationLink(value: RecipeLink(id: recipe.id)) {
                            RecipeCard(recipe: recipe)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Remove from cookbook", systemImage: "minus.circle", role: .destructive) {
                                Task { await remove(recipe) }
                            }
                        }
                        .task { await loadMore(after: recipe) }
                    }
                }
                .padding(16)
            }
        }
        .overlay {
            if recipes == nil {
                if let problem {
                    ContentUnavailableView("Couldn't load this cookbook", systemImage: "exclamationmark.triangle", description: Text(problem))
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle((current ?? cookbook).title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Rename", systemImage: "pencil") { naming = .rename(current ?? cookbook) }
            }
        }
        // Once: coming back from a recipe keeps the pages already read and the place in them.
        .task { if recipes == nil { await load() } }
        .refreshable { await load() }
        .cookbookNaming($naming) {
            // The version moved on: a second rename needs the cookbook as it is now.
            if let fresh = try? await library.api.cookbooks().first(where: { $0.id == cookbook.id }) {
                current = fresh
            }
        }
        .problemAlert($failure)
    }

    /// Reads the cookbook again, as many recipes as are showing, so a refresh keeps the place.
    private func load() async {
        do {
            let page = try await library.api.recipes(in: cookbook, limit: min(200, max(40, recipes?.count ?? 0)))
            recipes = page.recipes
            total = page.total
            problem = nil
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private func loadMore(after recipe: RecipeSummary) async {
        guard let recipes, recipe.id == recipes.last?.id, recipes.count < total,
              let page = try? await library.api.recipes(in: cookbook, cursor: recipes.count) else { return }
        self.recipes = recipes + page.recipes.filter { new in !recipes.contains { $0.id == new.id } }
    }

    private func remove(_ recipe: RecipeSummary) async {
        withAnimation { recipes?.removeAll { $0.id == recipe.id } }
        do { try await library.api.file([recipe.id], in: cookbook, false) } catch {
            failure = error.localizedDescription
            await load()
        }
    }
}

/// Naming a new cookbook or renaming one, in an alert.
enum CookbookNaming: Identifiable {
    case new
    case rename(Cookbook)

    var id: String {
        switch self {
        case .new: "new"
        case .rename(let cookbook): cookbook.id
        }
    }
}

private struct CookbookNamingAlert: ViewModifier {
    @Binding var naming: CookbookNaming?
    let recipeIds: [String]
    let done: () async -> Void
    @Environment(LibraryModel.self) private var library
    @State private var text = ""
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .alert(
                title,
                isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })
            ) {
                TextField("Title", text: $text)
                Button("Cancel", role: .cancel) {}
                Button(isNew ? "Create" : "Save") { save() }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .onChange(of: naming?.id) {
                if case .rename(let cookbook) = naming { text = cookbook.title } else { text = "" }
            }
            .problemAlert($failure)
    }

    private var isNew: Bool { if case .new = naming { true } else { false } }
    private var title: LocalizedStringKey { isNew ? "New cookbook" : "Rename cookbook" }

    private func save() {
        let title = text.trimmingCharacters(in: .whitespaces)
        let action = naming
        Task {
            do {
                switch action {
                case .new: _ = try await library.api.createCookbook(title: title, recipeIds: recipeIds)
                case .rename(let cookbook): try await library.api.rename(cookbook, to: title)
                case nil: break
                }
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
            await done()
        }
    }
}

extension View {
    /// Shows the alert that names a new cookbook (holding `recipeIds`) or renames one.
    func cookbookNaming(
        _ naming: Binding<CookbookNaming?>, recipeIds: [String] = [], done: @escaping () async -> Void
    ) -> some View {
        modifier(CookbookNamingAlert(naming: naming, recipeIds: recipeIds, done: done))
    }
}

/// Files a recipe in cookbooks, or takes it out: a tick per cookbook.
struct AddToCookbookSheet: View {
    let recipeId: String
    let name: String
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var cookbooks: [Cookbook]?
    @State private var holding: Set<String> = []
    @State private var naming: CookbookNaming?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(cookbooks ?? []) { cookbook in
                        Button {
                            Task { await toggle(cookbook) }
                        } label: {
                            HStack {
                                Label(cookbook.title, systemImage: "book.closed")
                                    .foregroundStyle(.primary)
                                Spacer()
                                if holding.contains(cookbook.id) {
                                    Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                                }
                            }
                        }
                        .tint(.primary)
                        .accessibilityAddTraits(holding.contains(cookbook.id) ? .isSelected : [])
                    }
                    Button("New cookbook", systemImage: "plus") { naming = .new }
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.orange) }
                }
            }
            .overlay { if cookbooks == nil { ProgressView() } }
            .navigationTitle("Add to cookbook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
            .task { await load() }
            .cookbookNaming($naming, recipeIds: [recipeId]) { await load() }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        do {
            cookbooks = try await library.api.editableCookbooks().sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            holding = Set(try await library.api.cookbooks(holding: recipeId).map(\.id))
        } catch {
            problem = error.localizedDescription
            cookbooks = cookbooks ?? []
        }
    }

    private func toggle(_ cookbook: Cookbook) async {
        let adding = !holding.contains(cookbook.id)
        if adding { holding.insert(cookbook.id) } else { holding.remove(cookbook.id) }
        do {
            try await library.api.file([recipeId], in: cookbook, adding)
            problem = nil
        } catch {
            problem = error.localizedDescription
            if adding { holding.remove(cookbook.id) } else { holding.insert(cookbook.id) }
        }
    }
}
