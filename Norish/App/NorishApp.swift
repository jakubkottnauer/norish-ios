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
    /// The signed-in app's models, made once per sign-in.
    @State private var models: AppModels?

    var body: some View {
        Group {
            switch session.state {
            case .signedOut:
                WelcomeView()
                    .transition(.opacity)
            case .signedIn(let server, _):
                if let models, models.belongs(to: session.state) {
                    MainTabs(models: models)
                        // A new server or account starts every screen from scratch.
                        .id(server)
                        .transition(.opacity)
                }
            }
        }
        .onChange(of: session.state, initial: true) { _, state in
            guard case .signedIn(let server, let credential) = state else {
                models = nil
                return
            }
            if models?.belongs(to: state) != true {
                models = AppModels(api: NorishAPI(client: TRPCClient(server: server, credential: credential)))
            }
        }
        .animation(.smooth, value: session.state)
        .alert(
            "Your sign-in",
            isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.notice ?? "")
        }
    }
}
