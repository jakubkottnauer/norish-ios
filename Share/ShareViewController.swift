import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Norish" in the share sheet: imports the shared web page as a recipe.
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
    enum State: Equatable {
        case reading
        case noPage
        case signedOut
        case sending(URL)
        case queued(URL)
        case alreadyThere(URL)
        case failed(URL, String)
    }

    private(set) var state = State.reading
    var finish: () -> Void = {}
    var cancel: () -> Void = {}

    func run(_ items: [NSExtensionItem]) async {
        guard let url = await Self.webPage(in: items) else {
            state = .noPage
            return
        }
        await send(url)
    }

    func send(_ url: URL) async {
        guard let signIn = SignInStore.load() else {
            state = .signedOut
            return
        }
        state = .sending(url)
        let api = RecipeImportAPI(client: TRPCClient(server: signIn.server, credential: signIn.credential))
        do {
            let started = try await api.start(url: url.absoluteString)
            state = started.alreadyImported ? .alreadyThere(url) : .queued(url)
            try? await Task.sleep(for: .seconds(1.6))
            finish()
        } catch APIError.unauthorized {
            state = .signedOut
        } catch {
            state = .failed(url, error.localizedDescription)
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
                if let page {
                    Label(page.host() ?? page.absoluteString, systemImage: "link")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                }
                Spacer(minLength: 0)
                if case .failed(let url, _) = model.state {
                    Button {
                        Task { await model.send(url) }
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

    private var page: URL? {
        switch model.state {
        case .sending(let url), .queued(let url), .alreadyThere(let url), .failed(let url, _): url
        default: nil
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
        case .noPage: Image(systemName: "link.badge.plus").foregroundStyle(.secondary)
        case .signedOut: Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.orange)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    private var title: LocalizedStringKey {
        switch model.state {
        case .reading: "Reading the page…"
        case .sending: "Sending to Norish…"
        case .queued: "Importing"
        case .alreadyThere: "Already in your recipes"
        case .noPage: "Nothing to import"
        case .signedOut: "Sign in to Norish first"
        case .failed: "Couldn't import"
        }
    }

    private var detail: String? {
        switch model.state {
        case .queued: String(localized: "Your server is reading the recipe. It will show up in Norish in a moment.")
        case .noPage: String(localized: "Share a web page with a recipe on it.")
        case .signedOut: String(localized: "Open the Norish app and sign in to your server, then share again.")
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
