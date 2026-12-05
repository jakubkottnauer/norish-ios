import Foundation

/// Talks to Better Auth (`/api/auth`) and the public health endpoint, before there is a session.
struct AuthAPI: Sendable {
    let server: URL
    var session: URLSession = .norish

    struct Health: Decodable, Sendable {
        let status: String
        let version: String?
    }

    /// Confirms the address is a Norish server and says which version it runs.
    func health() async throws -> Health {
        var request = URLRequest(url: server.appending(path: "api/v1/health"))
        request.timeoutInterval = 10
        let (data, response) = try await load(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let health = try? JSONDecoder().decode(Health.self, from: data)
        else {
            throw APIError.server(code: "NOT_NORISH", message: String(localized: "No Norish server answered at that address."), status: 0)
        }
        return health
    }

    /// Signs in with email and password and returns the session cookie to send from now on.
    func signIn(email: String, password: String) async throws -> String {
        var request = authRequest("sign-in/email")
        request.httpBody = try JSONEncoder().encode(["email": email, "password": password])
        let (data, response) = try await load(request)
        let http = response as? HTTPURLResponse
        guard let http, (200..<300).contains(http.statusCode) else {
            throw Self.failure(data, status: http?.statusCode ?? 0)
        }
        guard let cookie = Self.cookieHeader(from: http, for: request.url!), cookie.contains("session_token") else {
            throw APIError.server(code: "NO_SESSION", message: String(localized: "The server signed you in but sent no session."), status: http.statusCode)
        }
        return cookie
    }

    func signOut(cookie: String) async throws {
        var request = authRequest("sign-out")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.httpBody = Data("{}".utf8)
        _ = try await load(request)
    }

    private func authRequest(_ path: String) -> URLRequest {
        var request = URLRequest(url: server.appending(path: "api/auth").appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Better Auth checks the caller's origin against its trusted origins; the Norish app's
        // scheme is trusted on every server, and the Expo plugin reads it from this header.
        request.setValue("norish://", forHTTPHeaderField: "expo-origin")
        return request
    }

    private func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    /// The `name=value` pairs of every cookie the response set, joined as a `Cookie` header.
    static func cookieHeader(from response: HTTPURLResponse, for url: URL) -> String? {
        let fields = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
            if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        guard !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    private static func failure(_ data: Data, status: Int) -> APIError {
        struct Body: Decodable { let message: String?; let code: String? }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        if status == 401 || body?.code == "INVALID_EMAIL_OR_PASSWORD" {
            return .server(code: "INVALID_CREDENTIALS", message: String(localized: "That email and password don't match."), status: status)
        }
        return .server(code: body?.code ?? "HTTP_\(status)", message: body?.message ?? HTTPURLResponse.localizedString(forStatusCode: status), status: status)
    }
}
