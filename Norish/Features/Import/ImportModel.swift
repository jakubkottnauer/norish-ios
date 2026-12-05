import Foundation
import Observation

/// Recipe imports started in this app, followed until the server finishes them.
///
/// The server does the work in the background, so an import outlives the sheet that started it:
/// each one shows on the Recipes screen until it lands or fails. Imports shared from another app
/// through the Share extension are not followed here; they reach the library via live sync.
@Observable
final class ImportModel {
    struct Job: Identifiable, Equatable {
        let id = UUID()
        let source: Source
        var state: State
    }

    /// What a recipe is imported from.
    enum Source: Equatable {
        case page(URL)
        case photos([Data])
        case text(String)

        /// Short words for the job's row: a site's name, or what was sent.
        var name: String {
            switch self {
            case .page(let url): url.host()?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString
            case .photos(let photos): String(localized: "^[\(photos.count) photo](inflect: true)")
            case .text: String(localized: "your text")
            }
        }

        var detail: String? {
            switch self {
            case .page(let url): url.absoluteString
            case .photos, .text: nil
            }
        }
    }

    enum State: Equatable {
        case sending
        case importing(step: String?)
        case done(recipeId: String, alreadyThere: Bool)
        case failed(String)
    }

    private(set) var jobs: [Job] = []
    private let api: RecipeImportAPI
    private let library: LibraryModel

    init(api: RecipeImportAPI, library: LibraryModel) {
        self.api = api
        self.library = library
    }

    /// Whether the server's AI is on: it reads photos and plain text. Unknown until `checkAI()`.
    private(set) var canReadPhotos = false

    /// Whether the answer is in: a failed check (offline, a server error) is tried again on
    /// the next appearance rather than taking the photo imports away.
    @ObservationIgnored private var knowsAI = false

    func checkAI() async {
        do {
            canReadPhotos = try await api.aiEnabled()
            knowsAI = true
        } catch {
            // Keep what was known.
        }
    }

    /// Asks once per launch, not on every return to the Recipes screen.
    func checkAIOnce() async {
        guard !knowsAI else { return }
        await checkAI()
    }

    func start(_ url: URL) { start(.page(url)) }

    func start(_ source: Source) {
        let job = Job(source: source, state: .sending)
        jobs.insert(job, at: 0)
        Task { await follow(job.id) }
    }

    func dismiss(_ id: Job.ID) {
        jobs.removeAll { $0.id == id }
    }

    private func follow(_ id: Job.ID) async {
        guard let source = jobs.first(where: { $0.id == id })?.source else { return }
        do {
            switch source {
            case .page(let url):
                let started = try await api.start(url: url.absoluteString)
                if started.alreadyImported {
                    finish(id, recipeId: started.recipeId, alreadyThere: true)
                    return
                }
                update(id, .importing(step: nil))
                try await waitForImport(id, recipeId: started.recipeId)
            case .photos(let photos):
                let recipeId = try await api.start(photos: photos)
                update(id, .importing(step: nil))
                try await waitForQueued(id, recipeIds: [recipeId])
            case .text(let text):
                let recipeIds = try await api.start(text: text)
                update(id, .importing(step: nil))
                try await waitForQueued(id, recipeIds: recipeIds)
            }
        } catch {
            update(id, .failed(error.localizedDescription))
        }
    }

    /// Photo and text imports have no status of their own: they are pending on the server until
    /// they end, and then the recipe either exists or the server could not make one.
    private func waitForQueued(_ id: Job.ID, recipeIds: [String]) async throws {
        guard let first = recipeIds.first else {
            update(id, .failed(String(localized: "The server found no recipe in it.")))
            return
        }
        var hiccups = 0
        let deadline = Date.now.addingTimeInterval(15 * 60)
        while Date.now < deadline, jobs.contains(where: { $0.id == id }) {
            do {
                let pending = try await api.pending()
                hiccups = 0
                if pending.isDisjoint(with: recipeIds) {
                    if try await api.exists(first) {
                        finish(id, recipeId: first, alreadyThere: false)
                    } else if case .text = jobs.first(where: { $0.id == id })?.source, !canReadPhotos {
                        update(id, .failed(String(localized: "Without AI, your server reads only recipe data (JSON-LD or YAML), not plain text.")))
                    } else {
                        update(id, .failed(String(localized: "The server couldn't read a recipe from it.")))
                    }
                    return
                }
                try await Task.sleep(for: .seconds(2))
            } catch APIError.transport where hiccups < 5 {
                hiccups += 1
                try await Task.sleep(for: .seconds(2 * hiccups))
            }
        }
        if jobs.contains(where: { $0.id == id }) {
            update(id, .failed(String(localized: "Still importing on the server. It will show up in your recipes when it's done.")))
        }
    }

    private func waitForImport(_ id: Job.ID, recipeId: String) async throws {
        var hiccups = 0
        // A page usually takes seconds; AI extraction of a video can take minutes.
        let deadline = Date.now.addingTimeInterval(15 * 60)
        while Date.now < deadline, jobs.contains(where: { $0.id == id }) {
            do {
                let progress = try await api.progress(of: recipeId)
                hiccups = 0
                switch progress.status {
                case "completed":
                    finish(id, recipeId: recipeId, alreadyThere: false)
                    return
                case "failed":
                    update(id, .failed(progress.error ?? String(localized: "The server couldn't import this page.")))
                    return
                default:
                    update(id, .importing(step: progress.step))
                }
            } catch APIError.transport where hiccups < 5 {
                // The phone dropped off the network for a moment: the import goes on without it.
                hiccups += 1
                try await Task.sleep(for: .seconds(2 * hiccups))
            }
        }
        if jobs.contains(where: { $0.id == id }) {
            update(id, .failed(String(localized: "Still importing on the server. It will show up in your recipes when it's done.")))
        }
    }

    private func finish(_ id: Job.ID, recipeId: String, alreadyThere: Bool) {
        update(id, .done(recipeId: recipeId, alreadyThere: alreadyThere))
        Task {
            await library.load()
            // A finished import stays a moment, with a way to open it, then makes room.
            try? await Task.sleep(for: .seconds(12))
            dismiss(id)
        }
    }

    private func update(_ id: Job.ID, _ state: State) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].state = state
    }
}
