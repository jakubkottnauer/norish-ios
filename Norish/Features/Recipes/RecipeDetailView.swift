import AVKit
import SwiftUI

struct RecipeDetailView: View {
    let id: String
    /// The card's data, shown while the full recipe loads so the zoom lands on something.
    let preview: RecipeSummary?

    @Environment(Session.self) private var session
    @State private var sharing = false
    @State private var planning = false
    @State private var filing = false
    @State private var editing = false
    @Environment(GroceriesModel.self) private var groceries
    @Environment(ChromeState.self) private var chrome
    @Environment(LibraryModel.self) private var library
    @Environment(TimerCenter.self) private var timers
    @Environment(\.openURL) private var openURL
    @State private var recipe: Recipe?
    @State private var error: String?
    @State private var servings: Int?
    @State private var checked: Set<String> = []
    @State private var cooking = false
    @State private var addedToGroceries = false
    @State private var choosingGroceries = false
    @State private var chromeToken = UUID()
    @State private var editingNote = false
    @State private var converting = false
    @State private var problem: String?
    @State private var playing: PlayingVideo?
    /// The wait for a unit conversion, given up when the recipe closes.
    @State private var conversion: Task<Void, Never>?
    /// The width the recipe has. Wide enough (iPad, the open iPhone Duo, a wide split view), the
    /// ingredients sit beside the method, as on a cookbook spread.
    @State private var width: CGFloat = 0
    /// The height too: a short landscape screen (the open iPhone Duo) gets a shorter photo.
    @State private var height: CGFloat = 0
    @State private var onScreen = false

    private var isWide: Bool { width >= 640 }
    /// The ingredient column: narrower on the open iPhone Duo and the iPad mini than on a big iPad.
    private var sideColumn: CGFloat { width >= 1000 ? 380 : width >= 760 ? 300 : 260 }

    private var name: String { recipe?.name ?? preview?.name ?? "" }
    private var baseServings: Int { max(recipe?.servings ?? preview?.servings ?? 1, 1) }
    private var scale: Double { Double(servings ?? baseServings) / Double(baseServings) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, width >= 900 ? 40 : isWide ? 28 : 20)
                    .padding(.top, isWide ? 28 : 20)
                    .padding(.bottom, 120)
                    // Lines stay a readable length on the widest screens.
                    .frame(maxWidth: 1180, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
            // Whole points only: the layout must not chase its own fractions.
            if abs(new.width - width) >= 1 { width = new.width.rounded() }
            if abs(new.height - height) >= 1 { height = new.height.rounded() }
            // Resizing (unfolding, a split view) can rebuild the tabs, whose root then reports
            // itself back on screen: say again, after it, that this recipe is still open.
            if onScreen { Task { chrome.opened(chromeToken) } }
        }
        .ignoresSafeArea(edges: .top)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { cookButton }
        // Reads again when someone else edits this recipe.
        .task(id: library.revision(of: id)) { await load() }
        // The recipe gets the whole screen: the tab's root hides the tab bar and accessory.
        .onAppear {
            onScreen = true
            chrome.opened(chromeToken)
        }
        .onDisappear {
            onScreen = false
            chrome.closed(chromeToken)
            conversion?.cancel()
        }
        .refreshable { await load() }
        .fullScreenCover(isPresented: $cooking) {
            if let recipe { CookModeView(recipe: recipe, scale: scale) }
        }
        .sensoryFeedback(.success, trigger: addedToGroceries)
        .sheet(isPresented: $editingNote) {
            if let recipe { NoteSheet(recipe: recipe) { await load() } }
        }
        .sheet(item: $playing) { video in
            ServerVideoPlayer(
                url: video.url,
                // Only the server gets the sign-in; a video elsewhere is fetched without it.
                headers: session.server.map { ServerAddress.isSameOrigin(video.url, as: $0) } == true
                    ? session.credential?.headers ?? [:] : [:]
            )
        }
        .alert("Couldn't change the recipe", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    // MARK: Hero

    private var heroURL: URL? {
        session.server.flatMap { ServerAddress.resolve(recipe?.heroImage ?? preview?.image, against: $0) }
    }

    private var heroHeight: CGFloat {
        let tall: CGFloat = isWide ? 460 : 380
        return height > 0 ? min(tall, max(240, height * 0.45)) : tall
    }

    private var hero: some View {
        GeometryReader { proxy in
            let pull = max(proxy.frame(in: .scrollView).minY, 0)
            RemoteImage(url: heroURL) {
                RecipePlaceholder(name: name)
            }
            .frame(width: proxy.size.width, height: proxy.size.height + pull)
            .clipped()
            // The photo reaches under the status bar and toolbar, mirrored and blurred where it ends.
            .backgroundExtensionEffect()
            .offset(y: -pull)
        }
        .frame(height: heroHeight)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name)
                .font(.system(size: 34, weight: .bold, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            if let description = recipe?.description ?? preview?.description, !description.isEmpty {
                Text(description)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            facts
                .padding(.top, 4)
            if let recipe { links(recipe) }
            if recipe != nil { RatingRow(recipeId: id) }
        }

        if let recipe, isWide {
            HStack(alignment: .top, spacing: width >= 900 ? 48 : 32) {
                VStack(alignment: .leading, spacing: 0) {
                    ingredients(recipe)
                    NutritionSection(recipeId: recipe.id, version: recipe.version)
                }
                .frame(width: sideColumn)
                VStack(alignment: .leading, spacing: 0) {
                    if !recipe.watchable.isEmpty {
                        videos(recipe)
                            .padding(.bottom, 36)
                    }
                    steps(recipe)
                    notes(recipe)
                        .padding(.top, 36)
                    about(recipe)
                        .padding(.top, 36)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 36)
        } else if let recipe {
            if !recipe.watchable.isEmpty {
                videos(recipe)
                    .padding(.top, 28)
            }
            ingredients(recipe)
                .padding(.top, 32)
            steps(recipe)
                .padding(.top, 36)
            notes(recipe)
                .padding(.top, 36)
            NutritionSection(recipeId: recipe.id, version: recipe.version)
            about(recipe)
                .padding(.top, 36)
        } else if let error {
            ContentUnavailableView {
                Label("Couldn't open this recipe", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Try again") { Task { await load() } }.buttonStyle(.glass)
            }
            .padding(.top, 40)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        }
    }

    private var facts: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if let minutes = recipe?.minutes ?? preview?.minutes, minutes > 0 {
                    FactChip(symbol: "clock", text: DurationFormat.minutes(minutes))
                }
                if let calories = recipe?.calories {
                    FactChip(symbol: "flame", text: "\(calories) kcal")
                }
                Spacer(minLength: 0)
                ServingsStepper(servings: Binding(
                    get: { servings ?? baseServings },
                    set: { servings = $0 }
                ))
            }
        }
    }

    /// The source page and the video, one tap from the top of the recipe.
    @ViewBuilder
    private func links(_ recipe: Recipe) -> some View {
        let video = recipe.watchable.first
        if recipe.sourceURL != nil || video != nil {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    if let source = recipe.sourceURL, !VideoLink.isVideoSite(source) {
                        Button { openURL(source) } label: {
                            Label(Self.site(source), systemImage: "safari")
                                .lineLimit(1)
                        }
                        .accessibilityLabel("Open the source page, \(Self.site(source))")
                        .accessibilityIdentifier("source")
                    }
                    if let video {
                        Button { watch(video) } label: {
                            Label(videoTitle(video), systemImage: "play.rectangle.fill")
                                .lineLimit(1)
                        }
                        .accessibilityIdentifier("watch")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.glass)
            }
            .padding(.top, 2)
        }
    }

    private func videoTitle(_ video: RecipeVideo) -> String {
        guard let url = videoURL(video), VideoLink.isVideoSite(url) else { return String(localized: "Watch video") }
        return String(localized: "Watch on \(Self.site(url).components(separatedBy: ".").first?.capitalized ?? Self.site(url))")
    }

    private func videos(_ recipe: Recipe) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(recipe.watchable, id: \.video) { video in
                    Button { watch(video) } label: {
                        VideoThumbnail(still: still(of: video), duration: video.duration)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(videoTitle(video))
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func videoURL(_ video: RecipeVideo) -> URL? {
        session.server.flatMap { ServerAddress.resolve(video.video, against: $0) } ?? URL(string: video.video)
    }

    private func still(of video: RecipeVideo) -> URL? {
        if let thumbnail = video.thumbnail, let url = session.server.flatMap({ ServerAddress.resolve(thumbnail, against: $0) }) {
            return url
        }
        return videoURL(video).flatMap(VideoLink.thumbnail)
    }

    /// A video site's page opens in its app (or Safari); a file on the server plays here.
    private func watch(_ video: RecipeVideo) {
        guard let url = videoURL(video) else { return }
        if VideoLink.isVideoSite(url) { openURL(url) } else { playing = PlayingVideo(url: url) }
    }

    static func site(_ url: URL) -> String {
        (url.host() ?? url.absoluteString).replacingOccurrences(of: "www.", with: "")
    }

    private func ingredients(_ recipe: Recipe) -> some View {
        let sections = RecipeSection.group(recipe.orderedIngredients, heading: \.heading)
        return section("Ingredients") {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(sections) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        if let title = group.title {
                            SectionHeading(title)
                        }
                        ForEach(group.rows) { line in
                            IngredientRow(
                                line: line,
                                scale: scale,
                                isChecked: checked.contains(line.id)
                            ) {
                                withAnimation(.snappy) { checked.formSymmetricDifference([line.id]) }
                            }
                            if line.id != group.rows.last?.id { Divider().padding(.leading, 40) }
                        }
                    }
                }
            }
        }
    }

    private func steps(_ recipe: Recipe) -> some View {
        let sections = RecipeSection.group(recipe.orderedSteps, heading: \.heading)
        // Steps are numbered straight through the recipe; a Heading takes no number.
        let firstNumbers = sections.reduce(into: [Int]()) { starts, group in
            starts.append((starts.last ?? 1) + (starts.isEmpty ? 0 : sections[starts.count - 1].rows.count))
        }
        return section("Method") {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(sections) { group in
                    VStack(alignment: .leading, spacing: 18) {
                        if let title = group.title {
                            SectionHeading(title)
                        }
                        ForEach(Array(group.rows.enumerated()), id: \.offset) { offset, step in
                            let number = firstNumbers[group.id] + offset
                            StepRow(number: number, text: step.step,
                                    timerLabel: String(localized: "Step \(number)"), recipe: recipe.name)
                        }
                    }
                }
            }
        }
    }

    /// The household's note on the recipe, written in place.
    private func notes(_ recipe: Recipe) -> some View {
        let note = recipe.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return section("Notes") {
            if note.isEmpty {
                Button { editingNote = true } label: {
                    Label("Add a note", systemImage: "square.and.pencil")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("add-note")
            } else {
                Button { editingNote = true } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Text(note)
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .multilineTextAlignment(.leading)
                        Image(systemName: "pencil")
                            .foregroundStyle(.tint)
                    }
                    .padding(16)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
                .accessibilityHint("Edits the note")
            }
        }
    }

    /// Who put the recipe in Norish, and where it comes from.
    @ViewBuilder
    private func about(_ recipe: Recipe) -> some View {
        let origin = [recipe.originRegion, recipe.originCountryName].compactMap { $0?.isEmpty == false ? $0 : nil }
        if recipe.author != nil || recipe.sourceURL != nil || recipe.provenanceNote?.isEmpty == false || !origin.isEmpty {
            section("About this recipe") {
                VStack(alignment: .leading, spacing: 14) {
                    if let author = recipe.author {
                        HStack(spacing: 12) {
                            RemoteImage(url: session.server.flatMap { ServerAddress.resolve(author.image, against: $0) }, maxPixelSize: 120) {
                                Image(systemName: "person.crop.circle.fill")
                                    .resizable()
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 36, height: 36)
                            .clipShape(.circle)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Added to Norish by").font(.caption).foregroundStyle(.secondary)
                                Text(author.name ?? String(localized: "Someone in your household")).font(.subheadline.weight(.semibold))
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let source = recipe.sourceURL {
                        Button { openURL(source) } label: {
                            AboutRow(symbol: "safari", title: "Originally from", value: Self.site(source), link: true)
                        }
                        .buttonStyle(.plain)
                    }
                    if !origin.isEmpty {
                        AboutRow(symbol: "globe.europe.africa", title: "Origin", value: origin.joined(separator: ", "))
                    }
                    if let note = recipe.provenanceNote, !note.isEmpty {
                        AboutRow(symbol: "quote.opening", title: "Provenance", value: note)
                    }
                }
            }
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(.title2, design: .serif).weight(.bold))
            content()
        }
    }

    // MARK: Chrome

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            let favorite = library.isFavorite(id)
            Button {
                Task { await library.toggleFavorite(id) }
            } label: {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .foregroundStyle(favorite ? AnyShapeStyle(.pink) : AnyShapeStyle(.primary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .sensoryFeedback(.selection, trigger: favorite)
            .accessibilityLabel(favorite ? "Remove from favorites" : "Add to favorites")
            .accessibilityIdentifier("recipe-favorite")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                choosingGroceries = true
            } label: {
                Image(systemName: "basket")
            }
            .disabled(recipe == nil)
            .accessibilityLabel("Add ingredients to groceries")
        }
        if let recipe {
            ToolbarItem(placement: .topBarTrailing) { moreMenu(recipe) }
        }
    }

    private func moreMenu(_ recipe: Recipe) -> some View {
        Menu {
            Picker(selection: Binding(
                get: { recipe.systemUsed ?? .metric },
                set: { system in
                    conversion?.cancel()
                    conversion = Task { await convert(recipe, to: system) }
                }
            )) {
                Label("Metric", systemImage: "scalemass").tag(MeasurementSystem.metric)
                Label("US", systemImage: "cup.and.saucer").tag(MeasurementSystem.us)
            } label: {
                Label("Units", systemImage: "ruler")
            }
            .pickerStyle(.menu)
            Button(recipe.notes?.isEmpty == false ? "Edit note" : "Add a note", systemImage: "square.and.pencil") {
                editingNote = true
            }
            Menu {
                ForEach([1, 3, 5, 10, 15, 20, 30, 45, 60], id: \.self) { minutes in
                    Button(DurationFormat.minutes(minutes)) {
                        timers.start(minutes: minutes, label: String(localized: "Timer"), recipe: recipe.name)
                    }
                }
            } label: {
                Label("Start a timer", systemImage: "timer")
            }
            Button("Add to plan", systemImage: "calendar.badge.plus") { planning = true }
                .accessibilityIdentifier("recipe-plan")
            Button("Add to cookbook", systemImage: "books.vertical") { filing = true }
            Button("Edit recipe", systemImage: "pencil") { editing = true }
                .accessibilityIdentifier("recipe-edit")
            Divider()
            Button("Share with friends", systemImage: "square.and.arrow.up") { sharing = true }
                .accessibilityIdentifier("recipe-share")
            if let source = recipe.sourceURL {
                Button("Open source page", systemImage: "safari") { openURL(source) }
                ShareLink(item: source) { Label("Share original page", systemImage: "link") }
            }
        } label: {
            if converting {
                ProgressView()
            } else {
                Image(systemName: "ellipsis")
            }
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("recipe-more")
        .sheet(isPresented: $sharing) { ShareRecipeSheet(recipe: recipe) }
        .sheet(isPresented: $planning) { AddToPlanSheet(recipeId: recipe.id, name: recipe.name) }
        .sheet(isPresented: $filing) { AddToCookbookSheet(recipeId: recipe.id, name: recipe.name) }
        .sheet(isPresented: $editing) { RecipeEditorSheet(recipe: recipe) { await load() } }
        .sheet(isPresented: $choosingGroceries) {
            AddRecipeToGroceriesSheet(recipe: recipe, scale: scale) { addedToGroceries.toggle() }
        }
    }

    /// Switches the household's copy of the recipe to metric or US measurements. The server works
    /// it out in the background, so the recipe is read again until it shows the new system.
    private func convert(_ recipe: Recipe, to system: MeasurementSystem) async {
        guard system != recipe.systemUsed, let api = session.api else { return }
        converting = true
        defer { converting = false }
        do {
            try await api.convert(recipe, to: system)
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(500))
                let fresh = try await api.recipe(id: recipe.id)
                if fresh.systemUsed == system {
                    self.recipe = fresh
                    return
                }
            }
            problem = String(localized: "Your server is still converting this recipe. Pull to refresh in a moment.")
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private var cookButton: some View {
        VStack(spacing: 10) {
            TimerTray()
            startCooking
        }
        .animation(.snappy, value: timers.timers)
    }

    private var startCooking: some View {
        Button {
            cooking = true
        } label: {
            Label("Start cooking", systemImage: "frying.pan")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(recipe?.orderedSteps.isEmpty ?? true)
        .padding(.bottom, 8)
        .opacity(recipe == nil ? 0 : 1)
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            error = nil
            recipe = try await api.recipe(id: id)
            #if DEBUG
            if DebugLaunch.cook, recipe?.name == DebugLaunch.recipeName { cooking = true }
            #endif
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
            // Deleted, or no longer this household's: Spotlight should stop offering it.
            if case APIError.server(let code, _, _) = error, code == "NOT_FOUND" { RecipeSpotlight.forget([id]) }
        }
    }
}

// MARK: Pieces

struct FactChip: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
    }
}

/// Servings as a glass capsule: minus, the count, plus. Amounts below follow it.
struct ServingsStepper: View {
    @Binding var servings: Int

    var body: some View {
        HStack(spacing: 4) {
            Button { servings = max(1, servings - 1) } label: {
                Image(systemName: "minus").frame(width: 28, height: 28)
            }
            .disabled(servings <= 1)
            Label("\(servings)", systemImage: "person.2")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .contentTransition(.numericText(value: Double(servings)))
                .frame(minWidth: 52)
            Button { servings += 1 } label: {
                Image(systemName: "plus").frame(width: 28, height: 28)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .glassEffect(.regular.interactive(), in: .capsule)
        .animation(.snappy, value: servings)
        .sensoryFeedback(.selection, trigger: servings)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Servings")
        .accessibilityValue("\(servings)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: servings += 1
            case .decrement: servings = max(1, servings - 1)
            @unknown default: break
            }
        }
    }
}

/// A Heading row from the recipe ("For the sauce"): the part of the recipe below it.
struct SectionHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.tint)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct IngredientRow: View {
    let line: RecipeIngredient
    let scale: Double
    let isChecked: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isChecked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                Group {
                    if let quantity = IngredientFormat.quantity(amount: line.amount, unit: line.unit, scale: scale) {
                        Text("\(Text(quantity).bold()) \(line.ingredientName)")
                    } else {
                        Text(line.ingredientName)
                    }
                }
                .strikethrough(isChecked)
                .foregroundStyle(isChecked ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

struct StepRow: View {
    let number: Int
    let text: String
    var timerLabel: String?
    var recipe: String?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(.headline, design: .rounded).monospacedDigit())
                .frame(width: 32, height: 32)
                .glassEffect(.regular.tint(.accentColor.opacity(0.35)), in: .circle)
            VStack(alignment: .leading, spacing: 10) {
                Text(text)
                    .font(.body)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // "Simmer for 10 minutes" is a tap from a timer.
                if let timerLabel {
                    let durations = StepDuration.find(in: text)
                    if !durations.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(durations, id: \.self) { TimerButton(minutes: $0, label: timerLabel, recipe: recipe) }
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(.top, 5)
        }
    }
}

/// Plays a video stored on the server, which serves it only to someone signed in, so the
/// request carries the same credential the app's own requests do.
private struct ServerVideoPlayer: View {
    let url: URL
    let headers: [String: String]
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .ignoresSafeArea()
            .presentationDragIndicator(.visible)
            .onAppear {
                let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
                let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                self.player = player
                player.play()
            }
            .onDisappear { player?.pause() }
    }
}

private struct PlayingVideo: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct AboutRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let value: String
    var link = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(link ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if link { Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary) }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct VideoThumbnail: View {
    let still: URL?
    let duration: Double?

    var body: some View {
        RemoteImage(url: still) {
            LinearGradient(colors: [.gray.opacity(0.4), .gray.opacity(0.2)], startPoint: .top, endPoint: .bottom)
        }
        .frame(width: 220, height: 124)
        .clipShape(.rect(cornerRadius: 18))
        .overlay {
            Image(systemName: "play.fill")
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .glassEffect(.regular.tint(.black.opacity(0.25)), in: .circle)
        }
        .overlay(alignment: .bottomTrailing) {
            if let duration, duration > 0 {
                Text(Duration.seconds(duration).formatted(.time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: .capsule)
                    .padding(8)
            }
        }
    }
}

/// The recipe's note, edited in a sheet and saved for the household.
private struct NoteSheet: View {
    let recipe: Recipe
    let saved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false
    @State private var error: String?
    /// Someone else saved the recipe while this was open: a second Save would overwrite them.
    @State private var stale = false
    /// The recipe as it was when the sheet opened, whose version the save checks.
    @State private var base: Recipe
    @FocusState private var focused: Bool

    init(recipe: Recipe, saved: @escaping () async -> Void) {
        self.recipe = recipe
        self.saved = saved
        _text = State(initialValue: recipe.notes ?? "")
        _base = State(initialValue: recipe)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $text)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))
                    .accessibilityIdentifier("note-text")
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
                }
                Text("Everyone in your household sees this note.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .navigationTitle(recipe.notes?.isEmpty == false ? "Edit note" : "Add a note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save", systemImage: "checkmark", role: .confirm) { Task { await save() } }
                            .disabled(text == (base.notes ?? "") || stale)
                            .accessibilityIdentifier("note-save")
                    }
                }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                focused = true
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        guard let api = session.api else { return }
        saving = true
        defer { saving = false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let result = try await api.setNotes(trimmed.isEmpty ? nil : trimmed, of: base)
            if result.stale {
                error = String(localized: "Someone changed this recipe just now. Close this and try again.")
                stale = true
                await saved()
                return
            }
            await saved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Your stars for the recipe, tap again to clear, and the household's average.
private struct RatingRow: View {
    let recipeId: String
    @Environment(Session.self) private var session
    @State private var ratings: NorishAPI.Ratings?
    /// The latest tap's write: taps go to the server in order, and only the last reads back.
    @State private var writing: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        rate(ratings?.mine == star ? nil : star)
                    } label: {
                        Image(systemName: star <= (ratings?.mine ?? 0) ? "star.fill" : "star")
                            .font(.title3)
                            .foregroundStyle(star <= (ratings?.mine ?? 0) ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(star) stars")
                }
            }
            .sensoryFeedback(.selection, trigger: ratings?.mine)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your rating")
            if let ratings, let average = ratings.average, ratings.count > 0 {
                Text("\(average, format: .number.precision(.fractionLength(0...1))) average · ^[\(ratings.count) rating](inflect: true)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if ratings?.mine == nil {
                Text("Rate it")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
        .task { await load() }
    }

    private func load() async {
        guard let api = session.api else { return }
        ratings = try? await api.ratings(of: recipeId)
    }

    private func rate(_ stars: Int?) {
        guard let api = session.api else { return }
        withAnimation(.snappy) { ratings = ratings.map { r in var r = r; r.mine = stars; return r } }
        let previous = writing
        previous?.cancel()
        writing = Task {
            // A tap superseded before it was sent is never sent; one already sent finishes first.
            await previous?.value
            guard !Task.isCancelled else { return }
            try? await api.rate(recipeId, stars)
            guard !Task.isCancelled else { return }
            // The server averages in the background; a refused rating reads back as it was.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await load()
        }
    }
}
