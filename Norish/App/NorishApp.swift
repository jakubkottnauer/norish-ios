import SwiftUI
import UserNotifications

@main
struct NorishApp: App {
    @State private var session = Session()

    init() {
        UNUserNotificationCenter.current().delegate = TimerNotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                #if DEBUG
                .task { await DebugLaunch.signInIfAsked(session) }
                #endif
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.reminders)) {
            await BackgroundRefresh.syncReminders()
        }
    }
}

struct RootView: View {
    @Environment(Session.self) private var session

    var body: some View {
        Group {
            switch session.state {
            case .signedOut:
                WelcomeView()
                    .transition(.opacity)
            case .signedIn(let server, let credential):
                MainTabs(api: NorishAPI(client: TRPCClient(server: server, credential: credential)))
                    // A new server or account starts every screen from scratch.
                    .id(server)
                    .transition(.opacity)
            }
        }
        .animation(.smooth, value: session.state)
    }
}
