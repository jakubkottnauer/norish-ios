import Foundation
import Observation

/// Who is signed in to which server. The server address lives in UserDefaults; how the app proves
/// itself (the session cookie, or an API key) lives in the Keychain.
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
        static let server = "server"
        static let lastServer = "lastServerAddress"
        static let credential = "credential"
    }

    init() {
        lastServerAddress = UserDefaults.standard.string(forKey: Keys.lastServer) ?? ""
        if let text = UserDefaults.standard.string(forKey: Keys.server), let server = URL(string: text),
           let credential = Keychain.read(Keys.credential, as: Credential.self) {
            state = .signedIn(server: server, credential: credential)
        } else {
            state = .signedOut
        }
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
        UserDefaults.standard.set(server.absoluteString, forKey: Keys.server)
        Keychain.write(credential, account: Keys.credential)
        state = .signedIn(server: server, credential: credential)
    }

    func signOut() {
        if case .signedIn(let server, .sessionCookie(let cookie)) = state {
            // Best effort: end the session on the server too, so the cookie stops working there.
            Task.detached { try? await AuthAPI(server: server).signOut(cookie: cookie) }
        }
        UserDefaults.standard.removeObject(forKey: Keys.server)
        Keychain.delete(Keys.credential)
        state = .signedOut
    }
}
