import SwiftUI
import UIKit

/// One step at a time, big enough to read from the counter, with the screen kept awake and any
/// duration in the step ("simmer for 10 minutes") one tap away from a timer.
struct CookModeView: View {
    let recipe: Recipe
    let scale: Double

    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var showingIngredients = false
    @State private var timers: [CookTimer] = []

    private var steps: [CookStep] { CookStep.build(recipe.orderedSteps) }

    var body: some View {
        let steps = steps
        NavigationStack {
            TabView(selection: $index) {
                ForEach(steps) { step in
                    StepPage(step: step, total: steps.count) { minutes in
                        startTimer(minutes: minutes, for: step)
                    }
                    .tag(step.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color(.systemGroupedBackground))
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingIngredients = true } label: { Image(systemName: "list.bullet") }
                        .accessibilityLabel("Ingredients")
                }
            }
            .safeAreaInset(edge: .bottom) { controls(count: steps.count) }
            .sheet(isPresented: $showingIngredients) {
                IngredientsSheet(recipe: recipe, scale: scale)
                    .presentationDetents([.medium, .large])
            }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sensoryFeedback(.selection, trigger: index)
    }

    private func controls(count: Int) -> some View {
        VStack(spacing: 12) {
            if !timers.isEmpty {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(timers) { timer in
                            TimerPill(timer: timer) { timers.removeAll { $0.id == timer.id } }
                        }
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.snappy) { index = max(0, index - 1) }
                    } label: {
                        Image(systemName: "chevron.left").font(.title2.weight(.semibold)).frame(width: 52, height: 52)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .disabled(index == 0)
                    .accessibilityLabel("Previous step")

                    Text("Step \(min(index + 1, count)) of \(count)")
                        .font(.headline.monospacedDigit())
                        .contentTransition(.numericText(value: Double(index)))
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .glassEffect(.regular, in: .capsule)

                    if index < count - 1 {
                        Button {
                            withAnimation(.snappy) { index += 1 }
                        } label: {
                            Image(systemName: "chevron.right").font(.title2.weight(.semibold)).frame(width: 52, height: 52)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Next step")
                    } else {
                        Button { dismiss() } label: {
                            Image(systemName: "checkmark").font(.title2.weight(.semibold)).frame(width: 52, height: 52)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Done")
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .animation(.snappy, value: timers)
    }

    private func startTimer(minutes: Int, for step: CookStep) {
        timers.append(CookTimer(label: String(localized: "Step \(step.number)"), ends: .now + Double(minutes * 60)))
    }
}

/// A step with its number and the section it falls in; headings are folded into the next step.
struct CookStep: Identifiable, Hashable {
    let id: Int
    let number: Int
    let section: String?
    let text: String

    static func build(_ steps: [Step]) -> [CookStep] {
        var result: [CookStep] = []
        var section: String?
        for step in steps {
            if let heading = step.heading {
                section = heading
                continue
            }
            result.append(CookStep(id: result.count, number: result.count + 1, section: section, text: step.step))
        }
        return result
    }
}

private struct StepPage: View {
    let step: CookStep
    let total: Int
    let startTimer: (Int) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let section = step.section {
                    SectionHeading(section)
                }
                Text(step.text)
                    .font(.system(size: 30, weight: .medium, design: .serif))
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)

                let durations = StepDuration.find(in: step.text)
                if !durations.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(durations, id: \.self) { minutes in
                            Button {
                                startTimer(minutes)
                            } label: {
                                Label(DurationFormat.minutes(minutes), systemImage: "timer")
                                    .font(.headline)
                                    .padding(.horizontal, 6)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.large)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Durations written into a step, in minutes: "10 minutes", "1 hour", "8–10 mins" (the longer end).
enum StepDuration {
    static func find(in text: String) -> [Int] {
        let pattern = /(\d+)(?:\s*[–-]\s*(\d+))?\s*(hours?|hrs?|h\b|minutes?|mins?|m\b)/
        var found: [Int] = []
        for match in text.matches(of: pattern.ignoresCase()) {
            guard let low = Int(match.1) else { continue }
            let value = match.2.flatMap { Int($0) } ?? low
            let minutes = match.3.lowercased().hasPrefix("h") ? value * 60 : value
            if minutes > 0, minutes <= 24 * 60, !found.contains(minutes) { found.append(minutes) }
        }
        return found
    }
}

struct CookTimer: Identifiable, Hashable {
    let id = UUID()
    let label: String
    let ends: Date
}

private struct TimerPill: View {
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
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .glassEffect(remaining == 0 ? .regular.tint(.orange).interactive() : .regular.interactive(), in: .capsule)
            .onChange(of: remaining == 0) { _, finished in if finished { rang = true } }
            .accessibilityLabel("\(timer.label) timer")
        }
        .sensoryFeedback(.warning, trigger: rang)
    }
}

private struct IngredientsSheet: View {
    let recipe: Recipe
    let scale: Double

    var body: some View {
        NavigationStack {
            List {
                ForEach(RecipeSection.group(recipe.orderedIngredients, heading: \.heading)) { group in
                    Section(group.title ?? "") {
                        ForEach(group.rows) { line in
                            HStack(alignment: .firstTextBaseline) {
                                Text(IngredientFormat.quantity(amount: line.amount, unit: line.unit, scale: scale) ?? "")
                                    .bold()
                                    .frame(minWidth: 70, alignment: .leading)
                                Text(line.ingredientName)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Ingredients")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
