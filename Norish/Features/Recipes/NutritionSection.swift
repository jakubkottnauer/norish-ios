import SwiftUI

/// A recipe's calories and macros per serving, with what a worked-out total left out and where
/// its numbers came from. Shows nothing when neither the recipe nor its lines give a number.
struct NutritionSection: View {
    let recipeId: String
    /// Changes when the recipe does, so an edit reads the numbers again.
    let version: Int
    @Environment(Session.self) private var session
    @State private var nutrition: RecipeNutrition?
    @State private var showsMore = false
    @State private var showsLeftOut = false

    var body: some View {
        Group {
            if let nutrition, let per = nutrition.perServing, nutrition.source != .none {
                content(nutrition, per)
            } else {
                // Something must appear for the numbers to be read at all.
                Color.clear.frame(height: 0)
            }
        }
        .task(id: version) {
            // The page moves this section between columns as its width changes, which starts it
            // afresh: what was read for this version is kept, not read again.
            let key = "\(recipeId)#\(version)"
            if let held = Self.read[key] {
                nutrition = held
                return
            }
            nutrition = try? await session.api?.nutrition(of: recipeId)
            if let nutrition { Self.read[key] = nutrition }
        }
    }

    /// The numbers read this launch, by recipe and version.
    private static var read: [String: RecipeNutrition] = [:]

    private func content(_ nutrition: RecipeNutrition, _ per: RecipeNutrition.PerServing) -> some View {
        let workedOut = nutrition.source == .workedOut
        let starred = workedOut && !nutrition.leftOut.isEmpty
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Nutrition")
                    .font(.system(.title2, design: .serif).weight(.bold))
                if workedOut && nutrition.estimated {
                    Text("Estimated")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.secondary.opacity(0.15), in: .capsule)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Per serving")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                tile(per.calories, unit: "kcal", label: "Calories", starred: starred)
                tile(per.fat, unit: "g", label: "Fat", starred: starred)
                tile(per.carbs, unit: "g", label: "Carbs", starred: starred)
                tile(per.protein, unit: "g", label: "Protein", starred: starred)
            }

            let extras = RecipeNutrition.extras.filter { per.extras?[$0.key] != nil }
            if !extras.isEmpty {
                DisclosureGroup(isExpanded: $showsMore) {
                    VStack(spacing: 8) {
                        ForEach(extras, id: \.key) { extra in
                            HStack {
                                Text(extra.name)
                                if !nutrition.isComplete(extra.key) { Text("*").foregroundStyle(.secondary) }
                                Spacer()
                                Text("\(Self.format(per.extras?[extra.key] ?? 0)) \(extra.unit)")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                        if extras.contains(where: { !nutrition.isComplete($0.key) }) {
                            Text("Not every ingredient has this value, so starred values may be higher.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text(showsMore ? "Fewer nutrients" : "More nutrients").font(.subheadline.weight(.medium))
                }
            }

            if workedOut { notes(nutrition) }
        }
        .padding(.top, 36)
        .accessibilityElement(children: .contain)
    }

    private func tile(_ value: Double?, unit: String, label: LocalizedStringKey, starred: Bool) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.map(Self.format) ?? "–")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                if value != nil {
                    Text(unit + (starred ? "*" : ""))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
        .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func notes(_ nutrition: RecipeNutrition) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !nutrition.leftOut.isEmpty {
                DisclosureGroup(isExpanded: $showsLeftOut) {
                    VStack(alignment: .leading, spacing: 4) {
                        // Two lines can match (salt twice, both "seasoning"), so by position.
                        ForEach(Array(nutrition.leftOut.enumerated()), id: \.offset) { _, line in
                            Text("\(line.name) · \(line.why)")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                } label: {
                    Text("^[\(nutrition.leftOut.count) line](inflect: true) not counted, so starred values may be higher")
                        .font(.caption)
                }
            }
            let sources = nutrition.creditNames
            Text(sources.isEmpty
                 ? String(localized: "Worked out from the ingredients.")
                 : String(localized: "Worked out from the ingredients, with \(sources.formatted(.list(type: .and))).")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private static func format(_ value: Double) -> String {
        value >= 10 ? value.formatted(.number.precision(.fractionLength(0)))
            : value.formatted(.number.precision(.fractionLength(0...1)))
    }
}
