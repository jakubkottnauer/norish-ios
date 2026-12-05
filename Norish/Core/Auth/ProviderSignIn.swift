import AuthenticationServices
import Foundation
import UIKit

/// The sign-in methods a server offers (`config.authProviders`, public).
nonisolated struct AuthProviders: Decodable, Sendable, Equatable {
    struct Provider: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let name: String
        let type: String?
    }

    let providers: [Provider]
    let registrationEnabled: Bool
    let passwordAuthEnabled: Bool

    /// OIDC, GitHub and Google: the ones that sign in through a browser.
    var browserProviders: [Provider] { providers.filter { $0.type == "oauth" } }
}

/// Signs in with OIDC, GitHub or Google the way Norish's Expo app does:
/// 1. ask Better Auth for the provider's authorization URL (`/sign-in/social`, `expo-origin: norish://`);
/// 2. open it in a web authentication session through the Expo plugin's `/expo-authorization-proxy`,
///    which first sets Better Auth's state cookie in that browser so the callback can check it;
/// 3. Better Auth finishes on `norish:///?cookie=<Set-Cookie>`, and the session cookie is kept.
@MainActor
final class ProviderSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    let server: URL
    private var session: ASWebAuthenticationSession?

    init(server: URL) { self.server = server }

    func signIn(provider: AuthProviders.Provider) async throws -> String {
        let authorization = try await authorizationURL(for: provider.id)
        let start = browserStart(for: authorization)
        let callback = try await openBrowser(at: start)

        let query = Self.formQuery(callback)
        if let error = query.first(where: { $0.name == "error" })?.value {
            throw Self.failure(error)
        }
        guard let raw = query.first(where: { $0.name == "cookie" })?.value,
              let cookie = Self.cookieHeader(fromSetCookie: raw), cookie.contains("session_token")
        else {
            throw APIError.server(code: "NO_SESSION", message: String(localized: "The server didn't send a session back."), status: 0)
        }
        return cookie
    }

    private func authorizationURL(for providerId: String) async throws -> URL {
        var request = URLRequest(url: server.appending(path: "api/auth/sign-in/social"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("norish://", forHTTPHeaderField: "expo-origin")
        // Errors come back to the app too (`?error=`), rather than to the server's web error page.
        request.httpBody = try JSONEncoder().encode([
            "provider": providerId, "callbackURL": "norish:///", "errorCallbackURL": "norish:///",
        ])

        struct Body: Decodable { let url: String?; let message: String? }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.norish.data(for: request)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let text = body?.url, let url = URL(string: text) else {
            throw APIError.server(code: "HTTP_\(status)", message: body?.message ?? String(localized: "The server couldn't start that sign-in."), status: status)
        }
        return url
    }

    /// The proxy only takes an https provider on another origin; anything else is opened as is
    /// (a development server, which skips the state check).
    private func browserStart(for authorization: URL) -> URL {
        guard authorization.scheme == "https", authorization.host() != server.host() else { return authorization }
        var proxy = URLComponents(url: server.appending(path: "api/auth/expo-authorization-proxy"), resolvingAgainstBaseURL: false)!
        proxy.queryItems = [URLQueryItem(name: "authorizationURL", value: authorization.absoluteString)]
        return proxy.url!
    }

    private func openBrowser(at url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme("norish")) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: APIError.transport(error?.localizedDescription ?? "Sign-in failed."))
                }
            }
            session.presentationContextProvider = self
            // No shared Safari cookies: no "wants to use … to sign in" prompt, and each sign-in
            // starts clean at the provider.
            session.prefersEphemeralWebBrowserSession = true
            self.session = session
            session.start()
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let key = scenes.flatMap(\.windows).first(where: \.isKeyWindow) { return key }
        return ASPresentationAnchor(windowScene: scenes.first!)
    }

    /// The `name=value` pairs of a comma-joined Set-Cookie header, leaving out cookies being cleared
    /// (`Max-Age=0` or no value). Commas inside `Expires=` dates do not split cookies.
    static func cookieHeader(fromSetCookie header: String) -> String? {
        var cookies: [String] = []
        var current = ""
        let scalars = Array(header)
        var index = 0
        while index < scalars.count {
            let char = scalars[index]
            if char == "," {
                // A comma starts a new cookie only when `name=` follows before any `;`.
                let rest = String(scalars[(index + 1)...])
                let next = rest.drop { $0 == " " }
                if let eq = next.firstIndex(of: "="), !next[..<eq].contains(";"), !next[..<eq].contains(" "),
                   !next[..<eq].isEmpty {
                    cookies.append(current)
                    current = ""
                    index += 1
                    continue
                }
            }
            current.append(char)
            index += 1
        }
        cookies.append(current)

        let pairs = cookies.compactMap { cookie -> String? in
            let parts = cookie.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let pair = parts.first, let eq = pair.firstIndex(of: "="), pair.index(after: eq) != pair.endIndex else { return nil }
            if parts.dropFirst().contains(where: { $0.lowercased() == "max-age=0" }) { return nil }
            return pair
        }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    /// The callback's query, read as a form: Better Auth writes spaces as `+` (a literal `+` in a
    /// cookie value arrives as `%2B`), which URLComponents leaves undecoded.
    static func formQuery(_ url: URL) -> [URLQueryItem] {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [] }
        let query = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        components.percentEncodedQuery = query
        return components.queryItems ?? []
    }

    private static func failure(_ code: String) -> APIError {
        let message: String = switch code {
        case "REGISTRATION_IS_CURRENTLY_DISABLED", "signup_disabled":
            String(localized: "This server isn't taking new accounts. Ask its admin to invite you.")
        case "account_not_linked":
            String(localized: "An account with this email already exists. Sign in with it and link this provider in Norish's settings.")
        default:
            String(localized: "The sign-in didn't complete (\(code)).")
        }
        return .server(code: code, message: message, status: 0)
    }
}

extension AuthAPI {
    func providers() async throws -> AuthProviders {
        try await TRPCClient(server: server, credential: nil).query("config.authProviders")
    }
}
