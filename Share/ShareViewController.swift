import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Norish" in the share sheet: imports the shared web page, or photos of a recipe, as a recipe.
///
/// It reads the server and credential the app saved in the shared Keychain item and queues the
/// import itself, so sharing from Safari never has to leave Safari. The server does the rest in
/// the background, and the recipe reaches the app through live sync.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.finish = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        model.cancel = { [weak self] in
            self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }

        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task { await model.run(items) }
    }
}

@Observable
final class ShareModel {
    /// What is being imported: a web page, or photos of a recipe for the server's AI to read.
    enum Shared: Equatable {
        case page(URL)
        case photos([Data])
    }

    enum State: Equatable {
        case reading
        case nothing
        case signedOut
        /// Photos need the server's AI, and it is off.
        case noAI
        case sending(Shared)
        case queued(Shared)
        case alreadyThere(Shared)
        case failed(Shared, String)
    }

    private(set) var state = State.reading
    var finish: () -> Void = {}
    var cancel: () -> Void = {}

    func run(_ items: [NSExtensionItem]) async {
        // A page shared from a browser may carry a picture too; the page is the recipe.
        if let url = await Self.webPage(in: items) {
            await send(.page(url))
        } else if Self.hasImages(items) {
            let photos = await Self.photos(in: items)
            await send(photos.isEmpty ? nil : .photos(photos))
        } else {
            state = .nothing
        }
    }

    func send(_ shared: Shared?) async {
        guard let shared else {
            state = .nothing
            return
        }
        guard let signIn = SignInStore.load() else {
            state = .signedOut
            return
        }
        state = .sending(shared)
        let api = RecipeImportAPI(client: TRPCClient(server: signIn.server, credential: signIn.credential))
        do {
            switch shared {
            case .page(let url):
                let started = try await api.start(url: url.absoluteString)
                state = started.alreadyImported ? .alreadyThere(shared) : .queued(shared)
            case .photos(let photos):
                guard try await api.aiEnabled() else {
                    state = .noAI
                    return
                }
                _ = try await api.start(photos: photos)
                state = .queued(shared)
            }
            try? await Task.sleep(for: .seconds(1.6))
            finish()
        } catch APIError.unauthorized {
            state = .signedOut
        } catch {
            state = .failed(shared, error.localizedDescription)
        }
    }

    /// The first web page among the shared things: a URL attachment, or a link inside shared text.
    private static func webPage(in items: [NSExtensionItem]) async -> URL? {
        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = await load(URL.self, from: provider),
                   let page = RecipeImportAPI.webPage(in: url.absoluteString) {
                    return page
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = await load(String.self, from: provider),
                   let page = RecipeImportAPI.webPage(in: text) {
                    return page
                }
            }
            if let text = item.attributedContentText?.string, let page = RecipeImportAPI.webPage(in: text) {
                return page
            }
        }
        return nil
    }

    private static func hasImages(_ items: [NSExtensionItem]) -> Bool {
        items.flatMap { $0.attachments ?? [] }.contains { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
    }

    /// The shared images as JPEGs, as many as the server reads, in the order shared. Each is read
    /// from its file and scaled down before the next is touched, so only the small JPEGs are kept:
    /// a few full-size originals would not fit in a Share extension's memory.
    private static func photos(in items: [NSExtensionItem]) async -> [Data] {
        var photos: [Data] = []
        for provider in items.flatMap({ $0.attachments ?? [] })
        where provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            guard photos.count < RecipePhotos.limit else { break }
            if let jpeg = await RecipePhotos.jpeg(from: provider) { photos.append(jpeg) }
        }
        return photos
    }

    private static func load<T: _ObjectiveCBridgeable>(_ type: T.Type, from provider: NSItemProvider) async -> T?
    where T._ObjectiveCType: NSItemProviderReading, T: Sendable {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { value, _ in
                continuation.resume(returning: value)
            }
        }
    }
}

struct ShareView: View {
    let model: ShareModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer(minLength: 0)
                symbol
                    .font(.system(size: 52))
                    .frame(height: 64)
                    .contentTransition(.symbolEffect(.replace))
                VStack(spacing: 8) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                    if let detail {
                        Text(detail)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                if let shared {
                    caption(shared)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                }
                Spacer(minLength: 0)
                if case .failed(let shared, _) = model.state {
                    Button {
                        Task { await model.send(shared) }
                    } label: {
                        Text("Try again").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { ShareBackdrop() }
            .navigationTitle("Import to Norish")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .cancel) { model.cancel() }
                }
                if isFinished {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark", role: .confirm) { model.finish() }
                    }
                }
            }
        }
        // The app's accent (#336640); the extension has no asset catalog of its own.
        .tint(Color(red: 0.2, green: 0.4, blue: 0.25))
        .animation(.snappy, value: model.state)
    }

    private var shared: ShareModel.Shared? {
        switch model.state {
        case .sending(let shared), .queued(let shared), .alreadyThere(let shared), .failed(let shared, _): shared
        default: nil
        }
    }

    private var isPhotos: Bool {
        if case .photos = shared { true } else { false }
    }

    @ViewBuilder private func caption(_ shared: ShareModel.Shared) -> some View {
        switch shared {
        case .page(let url): Label(url.host() ?? url.absoluteString, systemImage: "link")
        case .photos(let photos): Label("^[\(photos.count) photo](inflect: true)", systemImage: "photo.on.rectangle")
        }
    }

    private var isFinished: Bool {
        switch model.state {
        case .queued, .alreadyThere: true
        default: false
        }
    }

    @ViewBuilder private var symbol: some View {
        switch model.state {
        case .reading, .sending: ProgressView().controlSize(.large)
        case .queued, .alreadyThere: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .nothing: Image(systemName: "square.and.arrow.down").foregroundStyle(.secondary)
        case .signedOut: Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.orange)
        case .noAI: Image(systemName: "text.viewfinder").foregroundStyle(.orange)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    private var title: LocalizedStringKey {
        switch model.state {
        case .reading: "Getting it ready…"
        case .sending: "Sending to Norish…"
        case .queued: "Importing"
        case .alreadyThere: "Already in your recipes"
        case .nothing: "Nothing to import"
        case .signedOut: "Sign in to Norish first"
        case .noAI: "Your server can't read photos"
        case .failed: "Couldn't import"
        }
    }

    private var detail: String? {
        switch model.state {
        case .queued:
            isPhotos
                ? String(localized: "Your server is reading the photos. The recipe will show up in Norish when it's done.")
                : String(localized: "Your server is reading the recipe. It will show up in Norish in a moment.")
        case .nothing: String(localized: "Share a web page with a recipe on it, or photos of one.")
        case .signedOut: String(localized: "Open the Norish app and sign in to your server, then share again.")
        case .noAI: String(localized: "Reading photos needs AI, which is off on your server. An administrator can turn it on in the web app's settings.")
        case .failed(_, let message): message
        default: nil
        }
    }
}

private struct ShareBackdrop: View {
    var body: some View {
        LinearGradient(
            colors: [.clear, Color(red: 0.42, green: 0.66, blue: 0.48).opacity(0.25)],
            startPoint: .top, endPoint: .bottom
        )
        .background(Color(.systemBackground))
        .ignoresSafeArea()
    }
}
