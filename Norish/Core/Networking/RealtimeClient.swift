import Foundation
import Observation

/// Norish's realtime updates: tRPC subscriptions over one WebSocket at `{server}/trpc`.
///
/// - The upgrade carries the same credential as HTTP (`Cookie` or `x-api-key`) and no `Origin`.
/// - Each subscription starts with a Cursor Mark (`{"mark":"cursor"}`); events after it arrive as
///   `{meta, payload}`, each wrapped as `{id, data}` by tRPC's `tracked()`. Every frame carries a
///   cursor (`result.id`) that resumes the subscription
///   after a reconnect (`lastEventId`).
/// - `REALTIME_LAGGED` means the server could not replay what was missed: refetch, then
///   subscribe afresh. Changes before a fresh subscription's mark are not replayed either, so a
///   mark on a fresh subscription is also a cue to refetch.
/// - The server keeps the socket alive with a text `PING`, which must be answered with `PONG`.
@Observable
final class RealtimeClient {
    enum Status: Equatable { case idle, connecting, live, waiting, signedOut }

    /// What a subscription hands its owner.
    enum Event {
        /// Re-read this domain over HTTP: a fresh subscription began, or the server lost the thread.
        case refetch
        /// A domain event: its envelope's `payload`, as JSON.
        case payload(Data)
    }

    private(set) var status = Status.idle

    private let url: URL
    private let server: URL
    private let credential: Credential
    private var task: URLSessionWebSocketTask?
    private var subscriptions: [Int: Subscription] = [:]
    private var nextId = 1
    private var attempt = 0
    private var reconnect: Task<Void, Never>?
    private var connection = 0

    private struct Subscription {
        let path: String
        let handler: (Event) -> Void
        var cursor: String?
        var fresh = true
    }

    init?(server: URL, credential: Credential) {
        guard var components = URLComponents(url: server.appending(path: "trpc"), resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { return nil }
        self.url = url
        self.server = server
        self.credential = credential
    }

    /// Calls `handler` for every event on `path`, from now until `stop()`.
    func subscribe(_ path: String, handler: @escaping (Event) -> Void) {
        let id = nextId
        nextId += 1
        subscriptions[id] = Subscription(path: path, handler: handler)
        if status == .live { send(subscribeFrame(id)) }
    }

    func start() {
        guard task == nil, status != .signedOut else { return }
        connect()
    }

    /// Closes the socket (the app went to the background); `start()` resumes every subscription.
    func stop() {
        reconnect?.cancel()
        reconnect = nil
        connection += 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        if status != .signedOut { status = .idle }
    }

    // MARK: Connection

    private func connect() {
        status = .connecting
        connection += 1
        let current = connection
        var request = URLRequest(url: url)
        for (name, value) in credential.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let task = URLSession.norish.webSocketTask(with: request)
        self.task = task
        task.resume()
        // tRPC answers nothing until asked, so subscribing is the first proof the socket is open.
        status = .live
        for id in subscriptions.keys.sorted() { send(subscribeFrame(id)) }
        receive(on: task, connection: current)
    }

    private func receive(on task: URLSessionWebSocketTask, connection: Int) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, connection == self.connection else { return }
                switch result {
                case .success(let message):
                    self.attempt = 0
                    switch message {
                    case .string(let text): self.handle(text)
                    case .data(let data): self.handle(String(decoding: data, as: UTF8.self))
                    @unknown default: break
                    }
                    self.receive(on: task, connection: connection)
                case .failure:
                    self.closed(code: task.closeCode.rawValue)
                }
            }
        }
    }

    private func closed(code: Int) {
        task = nil
        switch code {
        case 4401:
            // The server refused the credential: stop until the app signs in again, and let the
            // session check whether it has ended.
            status = .signedOut
            NotificationCenter.default.post(name: .norishUnauthorized, object: server)
        default:
            // 4000 (the household changed), 1012 (server restart), or the network: try again.
            scheduleReconnect()
        }
    }

    private func scheduleReconnect() {
        status = .waiting
        attempt += 1
        // Full-jitter exponential backoff, capped at 30 s, as Norish's own clients do.
        let ceiling = min(30.0, 0.5 * pow(2, Double(min(attempt, 8))))
        let delay = Double.random(in: 0.25...max(0.25, ceiling))
        reconnect?.cancel()
        reconnect = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.task == nil, self.status == .waiting else { return }
            self.connect()
        }
    }

    private func send(_ text: String) {
        task?.send(.string(text)) { _ in }
    }

    // MARK: Frames

    private func subscribeFrame(_ id: Int) -> String {
        guard let subscription = subscriptions[id] else { return "" }
        var input: [String: Any] = [:]
        var params: [String: Any] = ["path": subscription.path]
        if let cursor = subscription.cursor {
            input["lastEventId"] = cursor
            params["lastEventId"] = cursor
        }
        params["input"] = ["json": input]
        let frame: [String: Any] = ["id": id, "method": "subscription", "params": params]
        let data = (try? JSONSerialization.data(withJSONObject: frame)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private func handle(_ text: String) {
        if text == "PING" { send("PONG"); return }
        if text == "PONG" { return }
        guard let data = text.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) else { return }
        // A server may batch frames into an array.
        for frame in (object as? [[String: Any]]) ?? [object as? [String: Any]].compactMap({ $0 }) {
            handle(frame: frame)
        }
    }

    private func handle(frame: [String: Any]) {
        if frame["method"] as? String == "reconnect" {
            // The server is restarting: reconnect now, resuming every subscription from its cursor.
            task?.cancel(with: .goingAway, reason: nil)
            task = nil
            connection += 1
            scheduleReconnect()
            return
        }
        guard let id = frame["id"] as? Int, var subscription = subscriptions[id] else { return }

        if let error = frame["error"] as? [String: Any] {
            let body = (error["json"] as? [String: Any]) ?? error
            if body["message"] as? String == "REALTIME_LAGGED" {
                subscription.cursor = nil
                subscription.fresh = true
                subscriptions[id] = subscription
                subscription.handler(.refetch)
                send(subscribeFrame(id))
            }
            return
        }

        guard let result = frame["result"] as? [String: Any], result["type"] as? String == "data" else { return }
        if let cursor = result["id"] as? String { subscription.cursor = cursor }
        // Tracked events arrive as `{"json": {"id": <cursor>, "data": <envelope>}}`.
        var json = (result["data"] as? [String: Any])?["json"]
        if let tracked = json as? [String: Any], tracked["id"] is String, let inner = tracked["data"] {
            json = inner
        }

        if (json as? [String: Any])?["mark"] as? String == "cursor" {
            let wasFresh = subscription.fresh
            subscription.fresh = false
            subscriptions[id] = subscription
            if wasFresh { subscription.handler(.refetch) }
            return
        }
        subscriptions[id] = subscription
        if let payload = (json as? [String: Any])?["payload"],
           let data = try? JSONSerialization.data(withJSONObject: payload) {
            subscription.handler(.payload(data))
        }
    }
}
