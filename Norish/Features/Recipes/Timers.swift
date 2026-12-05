import Observation
import SwiftUI
import UserNotifications

/// Kitchen timers, kept for the whole app: one started on a recipe keeps running in cook mode, on
/// another tab, and with the app closed, when a notification says it is done.
@Observable
final class TimerCenter {
    private(set) var timers: [CookTimer] = []

    /// `label` is short, for the pill ("Step 4"); `recipe` joins it in the notification.
    func start(minutes: Int, label: String, recipe: String? = nil) {
        let timer = CookTimer(label: label, recipe: recipe, ends: .now + Double(minutes * 60))
        timers.append(timer)
        Task { await notify(timer) }
    }

    func stop(_ timer: CookTimer) {
        timers.removeAll { $0.id == timer.id }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [timer.id.uuidString])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [timer.id.uuidString])
    }

    private func notify(_ timer: CookTimer) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Timer done")
        content.body = [timer.recipe, timer.label].compactMap { $0 }.joined(separator: " · ")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, timer.ends.timeIntervalSinceNow), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: timer.id.uuidString, content: content, trigger: trigger))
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

struct CookTimer: Identifiable, Hashable {
    let id = UUID()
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
