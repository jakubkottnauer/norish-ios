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

    /// Why the app signed itself out, shown once on the welcome screen.
    var notice: String?

    @ObservationIgnored private var refusalObserver: NSObjectProtocol?
    @ObservationIgnored private var checkingRefusal = false

    init() {
        lastServerAddress = UserDefaults.standard.string(forKey: Keys.lastServer) ?? ""
        if let stored = SignInStore.load() ?? Self.migrateLegacySignIn() {
            state = .signedIn(server: stored.server, credential: stored.credential)
        } else {
            state = .signedOut
        }
        refusalObserver = NotificationCenter.default.addObserver(
            forName: .norishUnauthorized, object: nil, queue: .main
        ) { [weak self] note in
            let server = note.object as? URL
            MainActor.assumeIsolated { self?.serverRefused(server) }
        }
    }

    /// A request was refused as signed out: the cookie expired or the API key was revoked.
    /// Asks the server once more who this is, and signs out only if it says no one, so a
    /// procedure that refuses for its own reasons does not end the session.
    func serverRefused(_ refusing: URL?) {
        guard !checkingRefusal, case .signedIn(let server, let credential) = state,
              refusing == nil || refusing == server else { return }
        checkingRefusal = true
        Task {
            defer { checkingRefusal = false }
            do {
                _ = try await NorishAPI(client: TRPCClient(server: server, credential: credential)).me()
            } catch APIError.unauthorized {
                guard self.state == .signedIn(server: server, credential: credential) else { return }
                notice = String(localized: "Your session on this server has ended. Sign in again.")
                signOut()
            } catch {
                // Offline or a server error: nothing says the sign-in is gone.
            }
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
        if !SignInStore.save(StoredSignIn(server: server, credential: credential)) {
            // It works for now, but the next launch and the Share extension won't find it.
            notice = String(localized: "Your sign-in couldn't be saved on this device, so you'll be asked to sign in again next time.")
        }
        state = .signedIn(server: server, credential: credential)
    }

    func signOut() {
        if case .signedIn(let server, .sessionCookie(let cookie)) = state {
            // Best effort: end the session on the server too, so the cookie stops working there.
            Task.detached { try? await AuthAPI(server: server).signOut(cookie: cookie) }
        }
        SignInStore.clear()
        RecipeSpotlight.clear()
        // A later sign-in starts Reminders afresh rather than reading what changed meanwhile as deletions.
        RemindersSync.forgetSnapshots()
        WidgetCenter.shared.reloadAllTimelines()
        state = .signedOut
    }
}
