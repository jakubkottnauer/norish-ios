#if DEBUG
import Foundation

/// Debug builds only: lets scripts drive the app without taps (screenshots, smoke runs).
///   NORISH_DEV_SERVER / NORISH_DEV_EMAIL / NORISH_DEV_PASSWORD  sign in on launch
///   NORISH_DEV_TAB      recipes | groceries | plan | search (on iPad also cookbooks | pantry)
///   NORISH_DEV_RECIPE   a recipe name to open on the Recipes tab
///   NORISH_DEV_COOK     1 to open that recipe's cook mode
///   NORISH_DEV_TIMER    minutes for a kitchen timer started on launch
///   NORISH_DEV_PROVIDER 1 to start the server's first OIDC/OAuth sign-in on the welcome screen
/// With simctl, pass them as SIMCTL_CHILD_<NAME>.
enum DebugLaunch {
    private static let env = ProcessInfo.processInfo.environment

    static var tab: MainTabs.TabID? {
        switch env["NORISH_DEV_TAB"] {
        case "groceries": .groceries
        case "plan": .plan
        case "search": .search
        case "recipes": .recipes
        case "cookbooks": .cookbooks
        case "pantry": .pantry
        default: nil
        }
    }

    static var recipeName: String? { env["NORISH_DEV_RECIPE"] }
    static var cook: Bool { env["NORISH_DEV_COOK"] == "1" }
    /// Once per launch: the tabs can be built more than once.
    static var timerMinutes: Int? {
        guard !timerStarted else { return nil }
        timerStarted = true
        return env["NORISH_DEV_TIMER"].flatMap(Int.init)
    }
    private static var timerStarted = false
    /// NORISH_DEV_PROVIDER=1 with NORISH_DEV_SERVER (and no email): start the first browser sign-in.
    static var providerSignIn: Bool { env["NORISH_DEV_PROVIDER"] == "1" }
    static var serverAddress: String? { env["NORISH_DEV_SERVER"] }

    static func signInIfAsked(_ session: Session) async {
        guard let text = env["NORISH_DEV_SERVER"], let server = ServerAddress.normalize(text),
              let email = env["NORISH_DEV_EMAIL"], let password = env["NORISH_DEV_PASSWORD"],
              session.server != server
        else { return }
        if let cookie = try? await AuthAPI(server: server).signIn(email: email, password: password) {
            session.signIn(server: server, credential: .sessionCookie(cookie))
        }
    }
}
#endif
