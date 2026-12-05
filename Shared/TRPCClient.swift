import Foundation

/// How a request proves who is asking: the Better Auth session cookie a password sign-in returned,
/// or an API key made in Norish's settings (the server opens a session for it).
nonisolated enum Credential: Codable, Equatable, Sendable {
    case sessionCookie(String)
    case apiKey(String)

    var headers: [String: String] {
        switch self {
        case .sessionCookie(let cookie): ["Cookie": cookie]
        case .apiKey(let key): ["x-api-key": key]
        }
    }
}

nonisolated enum APIError: LocalizedError, Equatable {
    case invalidServerAddress
    case unauthorized
    case server(code: String, message: String, status: Int)
    case transport(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidServerAddress: String(localized: "That doesn't look like a server address.")
        case .unauthorized: String(localized: "Your session has ended. Sign in again.")
        case .server(_, let message, _): message
        case .transport(let message): message
        case .decoding(let message): String(localized: "The server sent something this app can't read: \(message)")
        }
    }
}

/// Values superjson marks for the server to revive, keyed by their dotted path in the input.
/// Norish's tRPC transformer is superjson, so a `Date` has to travel as an ISO string plus this mark.
nonisolated struct SuperJSONMeta: Encodable, Sendable {
    var values: [String: [String]]

    static func dates(_ paths: String...) -> SuperJSONMeta {
        SuperJSONMeta(values: Dictionary(uniqueKeysWithValues: paths.map { ($0, ["Date"]) }))
    }
}

/// Calls Norish's tRPC procedures over HTTP (`/api/trpc/<path>`), unbatched, with superjson's envelope.
/// Queries are GET with `?input=`, mutations POST; both answer `{"result":{"data":{"json": …}}}`.
nonisolated struct TRPCClient: Sendable {
    let server: URL
    let credential: Credential?
    var session: URLSession = .norish

    func query<Output: Decodable & Sendable>(_ path: String, as _: Output.Type = Output.self) async throws -> Output {
        try await query(path, input: EmptyInput())
    }

    @concurrent func query<Output: Decodable & Sendable>(
        _ path: String,
        input: some Encodable,
        meta: SuperJSONMeta? = nil,
        as _: Output.Type = Output.self
    ) async throws -> Output {
        let envelope = try JSONCoding.encoder.encode(Envelope(json: input, meta: meta))
        var components = URLComponents(url: endpoint(path), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "input", value: String(decoding: envelope, as: UTF8.self))]
        // URLComponents leaves `+` alone, which a server reads as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        return try await send(request)
    }

    @concurrent func mutation<Output: Decodable & Sendable>(
        _ path: String,
        input: some Encodable,
        meta: SuperJSONMeta? = nil,
        as _: Output.Type = Output.self
    ) async throws -> Output {
        var request = URLRequest(url: endpoint(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The server pairs a mutation with its realtime echo by this id, so the echo is not applied twice.
        request.setValue(UUID().uuidString, forHTTPHeaderField: "x-operation-id")
        request.httpBody = try JSONCoding.encoder.encode(Envelope(json: input, meta: meta))
        return try await send(request)
    }

    /// A file in a multipart mutation, the way the web client sends `FormData` (no superjson on the way in).
    struct FilePart: Sendable {
        let field: String
        let filename: String
        let mimeType: String
        let data: Data
    }

    @concurrent func upload<Output: Decodable & Sendable>(
        _ path: String,
        files: [FilePart],
        as _: Output.Type = Output.self
    ) async throws -> Output {
        let boundary = "norish-\(UUID().uuidString)"
        var body = Data()
        for file in files {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(file.filename)\"\r\n".utf8))
            body.append(Data("Content-Type: \(file.mimeType)\r\n\r\n".utf8))
            body.append(file.data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: endpoint(path))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "x-operation-id")
        request.httpBody = body
        // Photos take longer to send than a JSON body.
        request.timeoutInterval = 120
        return try await send(request)
    }

    private func endpoint(_ path: String) -> URL {
        server.appending(path: "api/trpc").appending(path: path)
    }

    private func send<Output: Decodable & Sendable>(_ request: URLRequest) async throws -> Output {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("norish-ios", forHTTPHeaderField: "x-trpc-source")
        for (name, value) in credential?.headers ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            // A request given up on (a screen closed, a pull released) is not a failure to show.
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw APIError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if !(200..<300).contains(status) {
            if let failure = try? JSONCoding.decoder.decode(ErrorEnvelope.self, from: data) {
                let code = failure.error.json.data?.code ?? "UNKNOWN"
                if code == "UNAUTHORIZED" { throw Self.unauthorized(server) }
                throw APIError.server(code: code, message: failure.error.json.message, status: status)
            }
            if status == 401 { throw Self.unauthorized(server) }
            throw APIError.server(code: "HTTP_\(status)", message: HTTPURLResponse.localizedString(forStatusCode: status), status: status)
        }

        do {
            return try JSONCoding.decoder.decode(ResultEnvelope<Output>.self, from: data).result.data.json
        } catch let error as DecodingError {
            throw APIError.decoding(error.readableDescription)
        }
    }

    /// Tells whoever keeps the sign-in (the app's `Session`) that the server refused it.
    private static func unauthorized(_ server: URL) -> APIError {
        NotificationCenter.default.post(name: .norishUnauthorized, object: server)
        return .unauthorized
    }

    private struct Envelope<Input: Encodable>: Encodable {
        let json: Input
        let meta: SuperJSONMeta?
    }

    private struct ResultEnvelope<Output: Decodable & Sendable>: Decodable {
        struct Result: Decodable { let data: DataBox }
        struct DataBox: Decodable { let json: Output }
        let result: Result
    }

    private struct ErrorEnvelope: Decodable {
        struct Box: Decodable { let json: Body }
        struct Body: Decodable {
            let message: String
            let data: Info?
        }
        struct Info: Decodable { let code: String? }
        let error: Box
    }
}

/// A procedure that takes no input still gets `{"json": null}`-free envelope: an empty object.
nonisolated struct EmptyInput: Encodable, Sendable {}

/// Decodes nothing the server returns, for mutations whose answer the app does not read.
nonisolated struct Ignored: Decodable, Sendable {
    init(from decoder: Decoder) throws {}
}

nonisolated enum JSONCoding {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ISO8601.withFraction.string(from: date))
        }
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = ISO8601.withFraction.date(from: text) ?? ISO8601.plain.date(from: text)
                ?? ISO8601.day.date(from: text) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a date: \(text)")
        }
        return decoder
    }()
}

nonisolated enum ISO8601 {
    nonisolated(unsafe) static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) static let plain = ISO8601DateFormatter()

    nonisolated(unsafe) static let day: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter
    }()
}

nonisolated extension Notification.Name {
    /// A request was refused as signed out; the object is the server's URL.
    static let norishUnauthorized = Notification.Name("norish.unauthorized")
}

nonisolated extension URLSession {
    /// Cookies are kept by the app, in the Keychain, never by URLSession's shared jar.
    nonisolated static let norish: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()
}

nonisolated extension DecodingError {
    var readableDescription: String {
        func path(_ context: Context) -> String {
            context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        switch self {
        case .keyNotFound(let key, let context): return "missing \(path(context)).\(key.stringValue)"
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            return "\(path(context)): \(context.debugDescription)"
        @unknown default: return localizedDescription
        }
    }
}
