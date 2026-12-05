import Foundation
import Testing
@testable import Norish

@MainActor
struct AuditFixTests {
    @Test func credentialsGoOnlyToTheServer() {
        let server = URL(string: "https://food.example.com/norish")!
        #expect(ServerAddress.isSameOrigin(URL(string: "https://food.example.com/norish/recipes/a.jpg")!, as: server))
        #expect(ServerAddress.isSameOrigin(URL(string: "https://FOOD.example.com:443/x.jpg")!, as: server))
        #expect(!ServerAddress.isSameOrigin(URL(string: "https://i.ytimg.com/vi/abc/hqdefault.jpg")!, as: server))
        #expect(!ServerAddress.isSameOrigin(URL(string: "http://food.example.com/x.jpg")!, as: server))
        #expect(!ServerAddress.isSameOrigin(URL(string: "https://food.example.com:8443/x.jpg")!, as: server))
        #expect(!ServerAddress.isSameOrigin(URL(string: "https://food.example.com.evil.net/x.jpg")!, as: server))
    }

    @Test func dayKeysAreGregorianWhateverTheDeviceCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = .current
        let date = buddhist.date(from: DateComponents(year: 2569, month: 12, day: 5, hour: 12))!
        #expect(DayKey.string(date) == "2026-12-05")
        #expect(DayKey.date("2026-12-05").map { DayKey.string($0) } == "2026-12-05")
    }

    @Test func pantryNamesAreFoldedOnce() {
        let item = PantryItem(id: "p", userId: "u", ingredientId: "i", name: "Crème Fraîche", version: 1,
                              ancestorIds: [], localeNames: ["cs": "Zakysaná  smetana"])
        #expect(item.names.contains("creme fraiche"))
        #expect(item.names.contains("zakysana smetana"))
        #expect(item.covers(ingredientId: nil, name: "creme  FRAICHE"))
    }

    @Test func cancelledRequestsAreNotFailures() async {
        let client = TRPCClient(server: URL(string: "http://127.0.0.1:9")!, credential: nil)
        let task = Task { () -> Error? in
            do {
                _ = try await client.query("user.get", as: Ignored.self)
                return nil
            } catch {
                return error
            }
        }
        task.cancel()
        let error = await task.value
        #expect(error is CancellationError)
    }
}
