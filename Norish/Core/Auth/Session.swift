import Foundation
import Observation
import WidgetKit

/// Who is signed in to which server: the server and how the app proves itself (the session
/// cookie, or an API key) live together in the Keychain, where the Share extension reads them too.
@Observable
final class Session {
    enum State: Equatable {
        case signedOut
        case signedIn(server: URL, credential: Credential)
    }

    private(set) var state: State
    /// The address last typed on the welcome screen, kept after sign-out so it needn't be typed again.
    var lastServerAddress: String {
        didSet { UserDefaults.standard.set(lastServerAddress, forKey: Keys.lastServer) }
    }

    private enum Keys {
        static let lastServer = "lastServerAddress"
        // Where versions before the Share extension kept the sign-in.
        static let legacyServer = "server"
        static let legacyCredential = "credential"
    }

    init() {
        lastServerAddress = UserDefaults.standard.string(forKey: Keys.lastServer) ?? ""
        if let stored = SignInStore.load() ?? Self.migrateLegacySignIn() {
            state = .signedIn(server: stored.server, credential: stored.credential)
        } else {
            state = .signedOut
        }
    }

    /// Moves a sign-in kept the old way (server in UserDefaults, credential alone in the app's
    /// own Keychain group) into the shared item, so updating the app does not sign anyone out.
    private static func migrateLegacySignIn() -> StoredSignIn? {
        defer {
            UserDefaults.standard.removeObject(forKey: Keys.legacyServer)
            Keychain.delete(Keys.legacyCredential)
        }
        guard let text = UserDefaults.standard.string(forKey: Keys.legacyServer), let server = URL(string: text),
              let credential = Keychain.read(Keys.legacyCredential, as: Credential.self)
        else { return nil }
        let stored = StoredSignIn(server: server, credential: credential)
        SignInStore.save(stored)
        return stored
    }

    /// A session for SwiftUI previews and the demo, pointed nowhere real.
    init(previewServer: URL) {
        lastServerAddress = previewServer.absoluteString
        state = .signedIn(server: previewServer, credential: .apiKey("preview"))
    }

    var server: URL? {
        if case .signedIn(let server, _) = state { server } else { nil }
    }

    var credential: Credential? {
        if case .signedIn(_, let credential) = state { credential } else { nil }
    }

    var client: TRPCClient? {
        guard case .signedIn(let server, let credential) = state else { return nil }
        return TRPCClient(server: server, credential: credential)
    }

    func signIn(server: URL, credential: Credential) {
        SignInStore.save(StoredSignIn(server: server, credential: credential))
        state = .signedIn(server: server, credential: credential)
    }

    func signOut() {
        if case .signedIn(let server, .sessionCookie(let cookie)) = state {
            // Best effort: end the session on the server too, so the cookie stops working there.
            Task.detached { try? await AuthAPI(server: server).signOut(cookie: cookie) }
        }
        SignInStore.clear()
        RecipeSpotlight.clear()
        WidgetCenter.shared.reloadAllTimelines()
        state = .signedOut
    }
}
