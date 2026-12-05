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
        let url: URL
        var state: State

        var site: String { url.host()?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString }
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

    func start(_ url: URL) {
        let job = Job(url: url, state: .sending)
        jobs.insert(job, at: 0)
        Task { await follow(job.id) }
    }

    func dismiss(_ id: Job.ID) {
        jobs.removeAll { $0.id == id }
    }

    private func follow(_ id: Job.ID) async {
        guard let url = jobs.first(where: { $0.id == id })?.url else { return }
        do {
            let started = try await api.start(url: url.absoluteString)
            if started.alreadyImported {
                finish(id, recipeId: started.recipeId, alreadyThere: true)
                return
            }
            update(id, .importing(step: nil))
            try await waitForImport(id, recipeId: started.recipeId)
        } catch {
            update(id, .failed(error.localizedDescription))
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
