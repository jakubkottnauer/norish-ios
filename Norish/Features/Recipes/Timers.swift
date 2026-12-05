import ActivityKit
import Observation
import SwiftUI
import UserNotifications

/// Kitchen timers, kept for the whole app: one started on a recipe keeps running in cook mode, on
/// another tab, and with the app closed, when a notification says it is done.
@Observable
final class TimerCenter {
    private(set) var timers: [CookTimer] = [] {
        didSet { save() }
    }
    private let defaults: UserDefaults

    /// Timers outlive the app, so a relaunched app takes up the ones it saved and any still shown
    /// on the Lock Screen (Live Activities may be off, or the activity swiped away, while the
    /// notification still rings).
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let live = Activity<CookTimerAttributes>.activities.map { activity in
            CookTimer(
                id: activity.attributes.timerId, label: activity.attributes.label,
                recipe: activity.attributes.recipe, ends: activity.content.state.ends
            )
        }
        timers = Self.restored(saved: Self.saved(in: defaults), live: live)
        save()
    }

    /// A finished timer stays, as a "Done" pill, until it is dismissed; one that finished this long
    /// ago is not brought back on launch.
    static let keepFinished: TimeInterval = 4 * 60 * 60
    private static let key = "cookTimers"

    /// The saved timers and the Live Activities' together, soonest first; the system's copy wins.
    static func restored(saved: [CookTimer], live: [CookTimer], now: Date = .now) -> [CookTimer] {
        var byId: [UUID: CookTimer] = [:]
        for timer in saved where timer.ends > now.addingTimeInterval(-keepFinished) { byId[timer.id] = timer }
        for timer in live { byId[timer.id] = timer }
        return byId.values.sorted { $0.ends < $1.ends }
    }

    private static func saved(in defaults: UserDefaults) -> [CookTimer] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([CookTimer].self, from: $0) } ?? []
    }

    private func save() {
        if timers.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else if let data = try? JSONEncoder().encode(timers) {
            defaults.set(data, forKey: Self.key)
        }
    }

    /// `label` is short, for the pill ("Step 4"); `recipe` joins it in the notification.
    func start(minutes: Int, label: String, recipe: String? = nil) {
        let timer = CookTimer(label: label, recipe: recipe, ends: .now + Double(minutes * 60))
        timers.append(timer)
        Task { await notify(timer) }
        showOnLockScreen(timer)
    }

    /// Ends the timer; the returned task finishes once its Live Activity is gone too.
    @discardableResult
    func stop(_ timer: CookTimer) -> Task<Void, Never> {
        defer { removeNotification(timer) }
        timers.removeAll { $0.id == timer.id }
        return Task {
            for activity in Activity<CookTimerAttributes>.activities where activity.attributes.timerId == timer.id {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private func isRunning(_ timer: CookTimer) -> Bool {
        timers.contains { $0.id == timer.id }
    }

    private func removeNotification(_ timer: CookTimer) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [timer.id.uuidString])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [timer.id.uuidString])
    }

    /// Redraws the activities of timers that ran out while the app was away as done.
    func markFinished() {
        Task {
            for activity in Activity<CookTimerAttributes>.activities
            where !activity.content.state.done && activity.content.state.ends <= .now {
                var state = activity.content.state
                state.done = true
                await activity.update(ActivityContent(state: state, staleDate: nil))
            }
        }
    }

    /// Once the timer runs out the activity goes stale and says it is done, until the timer is
    /// stopped in the app or the system takes it away.
    private func showOnLockScreen(_ timer: CookTimer) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = CookTimerAttributes(timerId: timer.id, label: timer.label, recipe: timer.recipe, started: .now)
        let content = ActivityContent(state: CookTimerAttributes.ContentState(ends: timer.ends), staleDate: timer.ends)
        _ = try? Activity.request(attributes: attributes, content: content)
    }

    private func notify(_ timer: CookTimer) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        // The first time, that waits on the permission prompt; a timer stopped meanwhile gets no
        // notification, as `stop` had nothing to take away yet.
        guard isRunning(timer) else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Timer done")
        content.body = [timer.recipe, timer.label].compactMap { $0 }.joined(separator: " · ")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, timer.ends.timeIntervalSinceNow), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: timer.id.uuidString, content: content, trigger: trigger))
        // Stopped while it was being added: take it away again.
        if !isRunning(timer) { removeNotification(timer) }
    }
}

/// Shows a timer's notification while Norish is open too: the pill rings, and so does the phone.
final class TimerNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = TimerNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

struct CookTimer: Identifiable, Hashable, Codable {
    var id = UUID()
    let label: String
    var recipe: String?
    let ends: Date
}

/// The running timers as a row of glass pills; tapping one stops it.
struct TimerTray: View {
    @Environment(TimerCenter.self) private var center

    var body: some View {
        if !center.timers.isEmpty {
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(center.timers) { timer in
                            TimerPill(timer: timer) { center.stop(timer) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Starts a timer: the durations a step names, or a few common ones.
struct TimerButton: View {
    @Environment(TimerCenter.self) private var center
    let minutes: Int
    let label: String
    var recipe: String?

    var body: some View {
        Button {
            center.start(minutes: minutes, label: label, recipe: recipe)
        } label: {
            Label(DurationFormat.minutes(minutes), systemImage: "timer")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.glass)
        .accessibilityLabel("Start a \(DurationFormat.minutes(minutes)) timer")
    }
}

struct TimerPill: View {
    let timer: CookTimer
    let dismiss: () -> Void
    @State private var rang = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, timer.ends.timeIntervalSince(context.date))
            Button(action: dismiss) {
                HStack(spacing: 6) {
                    Image(systemName: remaining == 0 ? "bell.and.waves.left.and.right.fill" : "timer")
                        .symbolEffect(.wiggle, isActive: remaining == 0)
                    Group {
                        if remaining == 0 {
                            Text("Done")
                        } else {
                            Text(timerInterval: context.date...timer.ends, countsDown: true)
                        }
                    }
                    .monospacedDigit()
                    Text(timer.label)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 140)
                        .fixedSize()
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .glassEffect(remaining == 0 ? .regular.tint(.orange).interactive() : .regular.interactive(), in: .capsule)
            .onChange(of: remaining == 0) { _, finished in if finished { rang = true } }
            .accessibilityLabel("\(timer.label) timer")
            .accessibilityHint("Stops the timer")
        }
        .sensoryFeedback(.warning, trigger: rang)
    }
}
