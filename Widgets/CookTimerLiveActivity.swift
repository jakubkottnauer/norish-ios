import ActivityKit
import SwiftUI
import WidgetKit

/// A kitchen timer counting down on the Lock Screen and in the Dynamic Island.
struct CookTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CookTimerAttributes.self) { context in
            LockScreenTimer(context: context)
                .padding(16)
                .activityBackgroundTint(.black.opacity(0.35))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TimerIcon(done: context.isStale || context.state.done)
                        .font(.title2)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(context: context)
                        .font(.system(.title, design: .rounded).weight(.semibold))
                        .frame(maxWidth: 120, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Caption(attributes: context.attributes)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                TimerIcon(done: context.isStale || context.state.done)
            } compactTrailing: {
                Countdown(context: context)
                    .frame(maxWidth: 52)
            } minimal: {
                TimerIcon(done: context.isStale || context.state.done)
            }
            .keylineTint(.orange)
        }
    }
}

private struct LockScreenTimer: View {
    let context: ActivityViewContext<CookTimerAttributes>

    var body: some View {
        HStack(spacing: 14) {
            TimerIcon(done: context.isStale || context.state.done)
                .font(.title)
            Caption(attributes: context.attributes)
            Spacer(minLength: 8)
            Countdown(context: context)
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .frame(maxWidth: 150, alignment: .trailing)
        }
    }
}

private struct TimerIcon: View {
    let done: Bool

    var body: some View {
        Image(systemName: done ? "bell.and.waves.left.and.right.fill" : "timer")
            .foregroundStyle(.orange)
    }
}

private struct Caption: View {
    let attributes: CookTimerAttributes

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(attributes.label)
                .font(.headline)
            if let recipe = attributes.recipe {
                Text(recipe)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }
}

/// Counts down on the system clock; once the timer has run out the activity is stale and says so.
private struct Countdown: View {
    let context: ActivityViewContext<CookTimerAttributes>

    private var done: Bool { context.isStale || context.state.done || context.state.ends <= .now }

    var body: some View {
        Group {
            if done {
                Text("Done")
            } else {
                Text(timerInterval: context.attributes.started...context.state.ends, countsDown: true)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .foregroundStyle(.orange)
    }
}
