import PhotosUI
import SwiftUI

struct RecipesScreen: View {
    @Environment(LibraryModel.self) private var library
    @Environment(Session.self) private var session
    @Namespace private var zoom
    @State private var showingSettings = false
    @State private var showingImport = false
    @State private var showingPaste = false
    @State private var showingPhotos = false
    @State private var showingCamera = false
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @Environment(ImportModel.self) private var imports
    @State private var path = NavigationPath()
    @AppStorage("recipeTileSize") private var tileSize = TileSize.large

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: tileSize.minimumWidth, maximum: tileSize.maximumWidth),
                  spacing: tileSize.spacing, alignment: .top)]
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                ImportJobsList { path.append(RecipeLink(id: $0)) }
                CategoryChips()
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
                case .loaded where library.recipes.isEmpty && library.filter.isNarrowed:
                    ContentUnavailableView {
                        Label("No recipes match", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("Nothing in your library fits these filters.")
                    } actions: {
                        Button("Show all recipes") { library.filter = RecipeFilter(sort: library.filter.sort) }
                            .buttonStyle(.glass)
                    }
                    .padding(.top, 60)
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
                    FilterMenu()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Tile size", systemImage: tileSize.symbol) {
                        Picker("Tile size", selection: $tileSize.animation(.snappy)) {
                            ForEach(TileSize.allCases) { size in
                                Label(size.label, systemImage: size.symbol).tag(size)
                            }
                        }
                    }
                    .accessibilityIdentifier("tile-size")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Import a recipe", systemImage: "plus") {
                        Button("From a web page", systemImage: "link") { showingImport = true }
                        Button("Paste text", systemImage: "doc.on.clipboard") { showingPaste = true }
                        if imports.canReadPhotos {
                            Button("From photos", systemImage: "photo.on.rectangle") { showingPhotos = true }
                            if CameraPicker.isAvailable {
                                Button("Take a photo", systemImage: "camera") { showingCamera = true }
                            }
                        }
                    }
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
            .onChange(of: AppRoute.shared.recipeId, initial: true) { _, id in
                guard let id else { return }
                path = NavigationPath()
                path.append(RecipeLink(id: id))
                AppRoute.shared.recipeId = nil
            }
            .navigationDestination(for: RecipeLink.self) { link in
                RecipeDetailView(id: link.id, preview: nil)
            }
            .navigationDestination(for: CookbookRoute.self) { route in
                switch route {
                case .all: CookbooksScreen()
                case .one(let cookbook): CookbookScreen(cookbook: cookbook)
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(isPresented: $showingImport) { ImportSheet() }
            .sheet(isPresented: $showingPaste) { PasteImportSheet() }
            .photosPicker(
                isPresented: $showingPhotos, selection: $pickedPhotos,
                maxSelectionCount: RecipePhotos.limit, matching: .images
            )
            .onChange(of: pickedPhotos) { _, items in
                guard !items.isEmpty else { return }
                pickedPhotos = []
                Task {
                    let photos = await RecipePhotos.load(items)
                    if !photos.isEmpty { imports.start(.photos(photos)) }
                }
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPicker { image in
                    // A full-size capture is resized and encoded off the main thread, so the
                    // camera closes without a stall.
                    Task {
                        let photo = await Task.detached(priority: .userInitiated) { RecipePhotos.jpeg(image) }.value
                        if let photo { imports.start(.photos([photo])) }
                    }
                }
                .ignoresSafeArea()
            }
            .task { await imports.checkAIOnce() }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: tileSize.rowSpacing) {
            if library.state == .loading {
                ForEach(0..<6, id: \.self) { _ in RecipeCard.Skeleton(size: tileSize) }
            }
            ForEach(library.recipes) { recipe in
                NavigationLink(value: recipe) {
                    RecipeCard(recipe: recipe, size: tileSize, zoom: zoom)
                }
                .buttonStyle(.plain)
                .task { await library.loadMore(after: recipe) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
    }
}

/// The categories in use, as a row of glass chips over the grid: one tap shows only that category.
private struct CategoryChips: View {
    @Environment(LibraryModel.self) private var library
    @Environment(Session.self) private var session

    var body: some View {
        if !library.categories.isEmpty || library.total > 0 {
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        chip(nil, title: String(localized: "All"), image: nil)
                        favoritesChip
                        cookbooksChip
                        ForEach(library.categories, id: \.name) { category in
                            chip(category.name, title: category.name, image: category.image)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }
            }
            .scrollIndicators(.hidden)
            .padding(.bottom, 14)
        }
    }

    private var favoritesChip: some View {
        let selected = library.filter.favoritesOnly
        return Button {
            withAnimation(.snappy) { library.filter.favoritesOnly.toggle() }
        } label: {
            Label("Favorites", systemImage: selected ? "heart.fill" : "heart")
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .glassEffect(selected ? .regular.tint(.pink).interactive() : .regular.interactive(), in: .capsule)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("category-favorites")
    }

    private var cookbooksChip: some View {
        NavigationLink(value: CookbookRoute.all) {
            Label("Cookbooks", systemImage: "books.vertical")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .foregroundStyle(Color.primary)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityIdentifier("category-cookbooks")
    }

    private func chip(_ category: String?, title: String, image: String?) -> some View {
        // "All" undoes Favorites too; a category combines with it.
        let selected = category == nil
            ? library.filter.category == nil && !library.filter.favoritesOnly
            : library.filter.category == category
        return Button {
            withAnimation(.snappy) {
                // One change, so one read.
                var filter = library.filter
                filter.category = category
                if category == nil { filter.favoritesOnly = false }
                library.filter = filter
            }
        } label: {
            HStack(spacing: 7) {
                if let url = session.server.flatMap({ ServerAddress.resolve(image, against: $0) }) {
                    RemoteImage(url: url, maxPixelSize: 96) { Color.secondary.opacity(0.2) }
                        .frame(width: 24, height: 24)
                        .clipShape(.circle)
                }
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
            }
            .padding(.leading, image == nil ? 14 : 5)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .glassEffect(selected ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .capsule)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("category-\(category ?? "all")")
    }
}

/// Sort, cooking time, rating and tags, in one toolbar menu.
private struct FilterMenu: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var library = library
        Menu {
            Picker("Sort", selection: $library.filter.sort) {
                ForEach(RecipeFilter.Sort.allCases) { Text($0.label).tag($0) }
            }
            Menu {
                Picker("Ready in", selection: $library.filter.maxMinutes) {
                    Text("Any time").tag(Int?.none)
                    ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                        Text("Under \(DurationFormat.minutes(minutes))").tag(Int?.some(minutes))
                    }
                }
            } label: {
                Label("Ready in", systemImage: "clock")
                Text(library.filter.maxMinutes.map { String(localized: "Under \(DurationFormat.minutes($0))") }
                     ?? String(localized: "Any time"))
            }
            Menu {
                Picker("Rating", selection: $library.filter.minRating) {
                    Text("Any rating").tag(Int?.none)
                    ForEach([3, 4, 5], id: \.self) { stars in
                        Text(stars == 5 ? String(localized: "5 stars") : String(localized: "\(stars)+ stars"))
                            .tag(Int?.some(stars))
                    }
                }
            } label: {
                Label("Rating", systemImage: "star")
                Text(library.filter.minRating.map { String(localized: "\($0)+ stars") } ?? String(localized: "Any rating"))
            }
            Toggle(isOn: $library.filter.pantryOnly) {
                Label("Cookable from pantry", systemImage: "cabinet")
            }
            if !library.popularTags.isEmpty {
                Menu {
                    ForEach(library.popularTags, id: \.self) { tag in
                        Toggle(tag.capitalized, isOn: Binding(
                            get: { library.filter.tags.contains(tag) },
                            set: { on in
                                if on { library.filter.tags.insert(tag) } else { library.filter.tags.remove(tag) }
                            }
                        ))
                    }
                } label: {
                    Label("Tags", systemImage: "tag")
                    if !library.filter.tags.isEmpty {
                        Text(library.filter.tags.sorted().map(\.capitalized).formatted(.list(type: .and)))
                    }
                }
                .menuActionDismissBehavior(.disabled)
            }
            if library.filter.refinements > 0 {
                Divider()
                Button("Clear filters", systemImage: "xmark.circle", role: .destructive) {
                    var filter = library.filter
                    filter.tags = []
                    filter.maxMinutes = nil
                    filter.minRating = nil
                    filter.pantryOnly = false
                    library.filter = filter
                }
            }
        } label: {
            Label("Filter", systemImage: library.filter.refinements > 0
                  ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .accessibilityIdentifier("filter")
    }
}

/// How big the recipe cards are: large shows two across on a phone, compact three, with less text.
enum TileSize: String, CaseIterable, Identifiable {
    case large, compact

    var id: Self { self }
    var label: LocalizedStringKey { self == .large ? "Large" : "Compact" }
    var symbol: String { self == .large ? "square.grid.2x2" : "square.grid.3x3" }
    var minimumWidth: CGFloat { self == .large ? 160 : 100 }
    var maximumWidth: CGFloat { self == .large ? 260 : 170 }
    var spacing: CGFloat { self == .large ? 16 : 10 }
    var rowSpacing: CGFloat { self == .large ? 22 : 14 }
    var cornerRadius: CGFloat { self == .large ? 24 : 16 }
}

private extension View {
    @ViewBuilder func zoomSource(_ id: String, in zoom: Namespace.ID?, cornerRadius: CGFloat) -> some View {
        if let zoom {
            matchedTransitionSource(id: id, in: zoom) { $0.clipShape(.rect(cornerRadius: cornerRadius)) }
        } else {
            self
        }
    }
}

/// Opens a recipe known only by id (from the plan or a grocery line).
struct RecipeLink: Hashable {
    let id: String
}

struct RecipeCard: View {
    let recipe: RecipeSummary
    var size = TileSize.large
    /// Where the recipe page zooms from: the photo alone, since the source's clip shape would
    /// also cut the corners off the title under it.
    var zoom: Namespace.ID?
    @Environment(Session.self) private var session
    @Environment(LibraryModel.self) private var library

    private var compact: Bool { size == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            Color.clear
                .aspectRatio(4 / 5, contentMode: .fit)
                .overlay {
                    RemoteImage(url: session.server.flatMap { ServerAddress.resolve(recipe.image, against: $0) }) {
                        RecipePlaceholder(name: recipe.name)
                    }
                }
                .clipShape(.rect(cornerRadius: size.cornerRadius))
                .overlay(alignment: .bottomLeading) {
                    if let minutes = recipe.minutes, minutes > 0 {
                        Label(DurationFormat.minutes(minutes), systemImage: "clock")
                            .font((compact ? Font.caption2 : .caption).weight(.semibold))
                            .labelStyle(.titleAndIcon)
                            .padding(.horizontal, compact ? 7 : 10)
                            .padding(.vertical, compact ? 4 : 6)
                            .glassEffect(.regular, in: .capsule)
                            .padding(compact ? 6 : 10)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if library.isFavorite(recipe.id) {
                        Image(systemName: "heart.fill")
                            .font(compact ? .caption2 : .caption)
                            .foregroundStyle(.pink)
                            .padding(compact ? 5 : 7)
                            .glassEffect(.regular, in: .circle)
                            .padding(compact ? 6 : 10)
                            .accessibilityLabel("Favorite")
                    }
                }
                .zoomSource(recipe.id, in: zoom, cornerRadius: size.cornerRadius)

            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.name)
                    .font(.system(compact ? .subheadline : .headline, design: .serif).weight(compact ? .semibold : .regular))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !compact, let tag = recipe.tags.first {
                    Text(tag.name.capitalized)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, compact ? 2 : 4)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    struct Skeleton: View {
        var size = TileSize.large

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: size.cornerRadius).fill(.quaternary).aspectRatio(4 / 5, contentMode: .fit)
                RoundedRectangle(cornerRadius: 6).fill(.quaternary).frame(width: size == .large ? 120 : 70, height: 14)
            }
            .redacted(reason: .placeholder)
        }
    }
}
