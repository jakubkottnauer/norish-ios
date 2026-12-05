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
    @Environment(TimerCenter.self) private var timers
    /// Wide enough, the ingredients stay on screen beside the step instead of in a sheet.
    @State private var width: CGFloat = 0

    private var isWide: Bool { width >= 640 }

    private var steps: [CookStep] { CookStep.build(recipe.orderedSteps) }

    var body: some View {
        let steps = steps
        NavigationStack {
            HStack(spacing: 0) {
                if isWide {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Ingredients")
                            .font(.system(.title3, design: .serif).weight(.bold))
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                        CookIngredientsList(recipe: recipe, scale: scale)
                    }
                    .frame(width: width >= 1000 ? 360 : width >= 760 ? 300 : 260)
                    Divider().ignoresSafeArea()
                }
                TabView(selection: $index) {
                    ForEach(steps) { step in
                        StepPage(step: step, total: steps.count, large: isWide) { minutes in
                            startTimer(minutes: minutes, for: step)
                        }
                        .tag(step.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .safeAreaInset(edge: .bottom) { controls(count: steps.count) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
                if abs(new - width) >= 1 { width = new.rounded() }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(recipe.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .close) { dismiss() }
                }
                if !isWide {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showingIngredients = true } label: { Image(systemName: "list.bullet") }
                            .accessibilityLabel("Ingredients")
                    }
                }
            }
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
            TimerTray()
                .padding(.horizontal, -20)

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
        .animation(.snappy, value: timers.timers)
    }

    private func startTimer(minutes: Int, for step: CookStep) {
        timers.start(minutes: minutes, label: String(localized: "Step \(step.number)"), recipe: recipe.name)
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
    /// Read from across the counter on a big screen.
    var large = false
    let startTimer: (Int) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let section = step.section {
                    SectionHeading(section)
                }
                Text(step.text)
                    .font(.system(size: large ? 40 : 30, weight: .medium, design: .serif))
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
            .padding(large ? 40 : 24)
            .frame(maxWidth: large ? 820 : 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Durations written into a step, in minutes: "10 minutes", "1 hour", "8–10 mins" (the longer
/// end), "1.5 hours", "1 1/2 hours". A unit must end its word: "2 minced cloves" is no timer.
enum StepDuration {
    private static let pattern = /(\d+(?:[.,]\d+)?(?:\s+\d+\/\d+|\/\d+)?)(?:\s*[–-]\s*(\d+(?:[.,]\d+)?(?:\s+\d+\/\d+|\/\d+)?))?\s*(hours?|hrs?|h|minutes?|mins?|m)\b/

    static func find(in text: String) -> [Int] {
        var found: [Int] = []
        for match in text.matches(of: pattern.ignoresCase()) {
            guard let low = number(String(match.1)) else { continue }
            let value = match.2.flatMap { number(String($0)) } ?? low
            let minutes = Int((match.3.lowercased().hasPrefix("h") ? value * 60 : value).rounded())
            if minutes > 0, minutes <= 24 * 60, !found.contains(minutes) { found.append(minutes) }
        }
        return found
    }

    /// "1.5", "1,5", "1/2", "1 1/2".
    private static func number(_ text: String) -> Double? {
        var total = 0.0
        for part in text.split(separator: " ") {
            let pieces = part.split(separator: "/")
            if pieces.count == 2 {
                guard let a = Double(pieces[0]), let b = Double(pieces[1]), b != 0 else { return nil }
                total += a / b
            } else {
                guard let value = Double(part.replacingOccurrences(of: ",", with: ".")) else { return nil }
                total += value
            }
        }
        return total
    }
}

private struct IngredientsSheet: View {
    let recipe: Recipe
    let scale: Double

    var body: some View {
        NavigationStack {
            CookIngredientsList(recipe: recipe, scale: scale)
                .navigationTitle("Ingredients")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// The scaled ingredients, by section: in a sheet on a phone, beside the steps where there's room.
private struct CookIngredientsList: View {
    let recipe: Recipe
    let scale: Double

    var body: some View {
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
    }
}
