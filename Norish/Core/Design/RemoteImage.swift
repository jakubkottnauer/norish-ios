import SwiftUI
import UIKit

/// Loads recipe photos from the user's server. AsyncImage can't send the session cookie or API key,
/// and a private server serves photos only to someone signed in, so this fetches with credentials.
actor ImagePipeline {
    static let shared = ImagePipeline()

    private let cache = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    init() {
        cache.totalCostLimit = 120 * 1024 * 1024
    }

    func cached(_ url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func image(for url: URL, credential: Credential?) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        if let running = inFlight[url] { return await running.value }

        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url)
            for (name, value) in credential?.headers ?? [:] {
                request.setValue(value, forHTTPHeaderField: name)
            }
            guard let (data, response) = try? await URLSession.norish.data(for: request),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
                  let image = UIImage(data: data)
            else { return nil }
            // Decode off the main thread so scrolling a grid of photos stays smooth.
            return await image.byPreparingForDisplay() ?? image
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image {
            cache.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * 4))
        }
        return image
    }
}

struct RemoteImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: () -> Placeholder

    @Environment(Session.self) private var session
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = await ImagePipeline.shared.cached(url) {
                image = hit
                return
            }
            let loaded = await ImagePipeline.shared.image(for: url, credential: session.credential)
            withAnimation(.easeOut(duration: 0.25)) { image = loaded }
        }
    }
}

/// What stands in for a recipe without a photo: a soft gradient and the dish's initial.
struct RecipePlaceholder: View {
    let name: String

    var body: some View {
        // A stable hue per name (hashValue changes every launch).
        let hue = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        LinearGradient(
            colors: [Color(hue: hue, saturation: 0.35, brightness: 0.92), Color(hue: hue, saturation: 0.5, brightness: 0.75)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            Image(systemName: "fork.knife")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}
