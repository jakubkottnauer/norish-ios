import Foundation
import Testing
@testable import Norish

/// Live sync against the local dev server; passes without doing anything when none is running.
@MainActor
@Suite(.serialized)
struct RealtimeLiveTests {
    private func signedIn() async throws -> (NorishAPI, Credential)? {
        guard await LiveServerTests.available else { return nil }
        let api = try await LiveServerTests().api()
        return (api, api.client.credential!)
    }

    /// Waits for `condition`, polling the main actor, for up to `seconds`.
    private func eventually(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        while Date.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    @Test func aGroceryAddedElsewhereArrivesOverTheSocket() async throws {
        guard let (api, credential) = try await signedIn() else { return }
        let realtime = try #require(RealtimeClient(server: LiveServerTests.server, credential: credential))
        var marks = 0
        var names: [String] = []
        realtime.subscribe("groceries.onCreated") { event in
            switch event {
            case .refetch: marks += 1
            case .payload(let data):
                struct P: Decodable { let groceries: [Grocery] }
                names += (try? JSONCoding.decoder.decode(P.self, from: data))?.groceries.compactMap(\.name) ?? []
            }
        }
        realtime.start()
        #expect(await eventually(5) { marks == 1 }) // the fresh subscription's Cursor Mark

        let name = "live \(UUID().uuidString.prefix(6))"
        try await api.addGroceries([.init(name: name)])
        #expect(await eventually(5) { names.contains(name) })

        // Clean up.
        if let line = try await api.groceries().groceries.first(where: { $0.name == name }) {
            _ = try await api.delete([line])
        }
        realtime.stop()
    }

    @Test func theSocketSurvivesTheServersKeepalive() async throws {
        guard let (api, credential) = try await signedIn() else { return }
        let realtime = try #require(RealtimeClient(server: LiveServerTests.server, credential: credential))
        var deleted: [String] = []
        realtime.subscribe("groceries.onDeleted") { event in
            if case .payload(let data) = event {
                struct P: Decodable { let groceryIds: [String] }
                deleted += (try? JSONDecoder().decode(P.self, from: data))?.groceryIds ?? []
            }
        }
        realtime.start()
        let name = "keepalive \(UUID().uuidString.prefix(6))"
        try await api.addGroceries([.init(name: name)])
        let line = try #require(try await api.groceries().groceries.first { $0.name == name })

        // Past the server's 20 s ping and 5 s pong wait: an unanswered PING would have closed us.
        try await Task.sleep(for: .seconds(27))
        #expect(realtime.status == .live)
        _ = try await api.delete([line])
        #expect(await eventually(5) { deleted.contains(line.id) })
        realtime.stop()
    }

    @Test func aBadCredentialIsRefusedAndNotRetried() async throws {
        guard await LiveServerTests.available else { return }
        let realtime = try #require(RealtimeClient(server: LiveServerTests.server, credential: .sessionCookie("better-auth.session_token=nope")))
        realtime.subscribe("groceries.onCreated") { _ in }
        realtime.start()
        #expect(await eventually(5) { realtime.status == .signedOut })
    }
}
