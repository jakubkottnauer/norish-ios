import BackgroundTasks
import Foundation
import WidgetKit

/// Keeps the Reminders list in step while the app is closed. Leaving the app asks the system to
/// wake it in a while; each wake-up runs one sync pass and asks for the next. The system decides
/// when, and how often, from how the app is used.
enum BackgroundRefresh {
    /// Listed under `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
    static let reminders = "dev.norish.ios.reminders"

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: reminders)
        request.earliestBeginDate = .now.addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: reminders)
    }

    /// One pass, with the open app's sync if the app is still in memory, or a fresh one from the
    /// stored sign-in if the system launched it just for this.
    static func syncReminders() async {
        // A pass can bring groceries in from Reminders, which the widget shows.
        defer { WidgetCenter.shared.reloadAllTimelines() }
        if let sync = RemindersSync.current {
            guard sync.isEnabled else { return }
            schedule()
            await sync.refresh()
            return
        }
        guard let signIn = SignInStore.load() else { return }
        let api = NorishAPI(client: TRPCClient(server: signIn.server, credential: signIn.credential))
        let sync = RemindersSync(groceries: GroceriesModel(api: api), server: signIn.server)
        guard sync.isEnabled else { return }
        schedule()
        await sync.refresh()
    }
}
