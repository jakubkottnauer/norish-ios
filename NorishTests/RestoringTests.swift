import Foundation
import Testing
import UIKit
@testable import Norish

@MainActor
struct TimerRestoreTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func savedAndLiveTimersAreMergedSoonestFirst() {
        let shared = CookTimer(label: "Step 2", recipe: "Soup", ends: now + 600)
        let savedOnly = CookTimer(label: "Step 4", recipe: "Soup", ends: now + 60)
        let liveOnly = CookTimer(label: "Timer", recipe: nil, ends: now + 1200)
        let restored = TimerCenter.restored(saved: [shared, savedOnly], live: [shared, liveOnly], now: now)
        #expect(restored.map(\.id) == [savedOnly.id, shared.id, liveOnly.id])
    }

    @Test func aRecentlyFinishedTimerStaysButOneFinishedLongAgoIsDropped() {
        let recent = CookTimer(label: "Recent", ends: now - 60)
        let old = CookTimer(label: "Old", ends: now - TimerCenter.keepFinished - 60)
        let restored = TimerCenter.restored(saved: [recent, old], live: [], now: now)
        #expect(restored.map(\.label) == ["Recent"])
    }

    @Test func timersSurviveARelaunch() async throws {
        let defaults = try #require(UserDefaults(suiteName: "TimerRestoreTests"))
        defaults.removePersistentDomain(forName: "TimerRestoreTests")
        let timers = TimerCenter(defaults: defaults)
        timers.start(minutes: 5, label: "Step 1", recipe: "Pasta")
        let relaunched = TimerCenter(defaults: defaults)
        #expect(relaunched.timers.map(\.label).contains("Step 1"))
        // A stopped timer's Live Activity ends in the background; a relaunch after that finds neither.
        if let timer = relaunched.timers.first(where: { $0.label == "Step 1" }) { await relaunched.stop(timer).value }
        #expect(!TimerCenter(defaults: defaults).timers.contains { $0.label == "Step 1" })
        defaults.removePersistentDomain(forName: "TimerRestoreTests")
    }
}

struct RecipePhotoFileTests {
    @Test func aPhotoFileIsScaledToTheLongestSide() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 3600), format: format).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 3600))
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let jpeg = try #require(RecipePhotos.jpeg(contentsOf: url))
        #expect(UIImage(data: jpeg)?.size == CGSize(width: 800, height: 2400))
    }

    @Test func aFileThatIsNotAnImageGivesNothing() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(RecipePhotos.jpeg(contentsOf: url) == nil)
    }
}
