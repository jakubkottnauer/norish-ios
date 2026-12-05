import SwiftUI

/// Asks for a recipe's web address and hands it to the server to import.
struct ImportSheet: View {
    @Environment(ImportModel.self) private var imports
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var url: URL? { RecipeImportAPI.webPage(in: text) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Paste the link to a recipe on any website. Norish reads the page and adds the recipe to your library.")
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Image(systemName: "link")
                        .foregroundStyle(.tint)
                    TextField("https://…", text: $text)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit(submit)
                        .accessibilityIdentifier("import-url")
                    if !text.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .glassEffect(.regular.interactive(), in: .capsule)

                HStack {
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { text = first }
                    }
                    .buttonBorderShape(.capsule)
                    Spacer()
                }

                Button(action: submit) {
                    Text("Import recipe")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(url == nil)
                .accessibilityIdentifier("import-submit")
            }
            .padding(24)
            .frame(maxHeight: .infinity, alignment: .top)
            .navigationTitle("Import a recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
            // Focus once the sheet has settled; asking during its entrance is ignored.
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                focused = true
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() {
        guard let url else { return }
        imports.start(url)
        dismiss()
    }
}

/// Imports in progress, as glass rows above the recipe grid.
struct ImportJobsList: View {
    @Environment(ImportModel.self) private var imports
    let open: (String) -> Void

    var body: some View {
        if !imports.jobs.isEmpty {
            VStack(spacing: 10) {
                ForEach(imports.jobs) { job in
                    ImportJobRow(job: job, open: open) { imports.dismiss(job.id) }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .animation(.snappy, value: imports.jobs)
        }
    }
}

private struct ImportJobRow: View {
    let job: ImportModel.Job
    let open: (String) -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            icon
                .font(.title3)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        switch job.state {
        case .sending, .importing: ProgressView()
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    private var title: String {
        switch job.state {
        case .sending, .importing: String(localized: "Importing from \(job.source.name)")
        case .done(_, let alreadyThere):
            alreadyThere ? String(localized: "Already in your recipes") : String(localized: "Imported from \(job.source.name)")
        case .failed: String(localized: "Couldn't import from \(job.source.name)")
        }
    }

    private var detail: String {
        switch job.state {
        case .sending: String(localized: "Sending to your server…")
        case .importing(let step): step.map(Self.describe) ?? reading
        case .done: job.source.detail ?? String(localized: "Added to your recipes")
        case .failed(let message): message
        }
    }

    private var reading: String {
        switch job.source {
        case .page: String(localized: "Reading the page…")
        case .photos: String(localized: "Reading your photos…")
        case .text: String(localized: "Reading the recipe…")
        }
    }

    @ViewBuilder private var trailing: some View {
        switch job.state {
        case .done(let recipeId, _):
            Button("Open") { open(recipeId); dismiss() }
                .buttonStyle(.glass)
        case .failed:
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
        default:
            EmptyView()
        }
    }

    /// The import worker's steps (`dedupe-check`, `parsing`, `saving`), said plainly.
    private static func describe(_ step: String) -> String {
        switch step {
        case "dedupe-check": String(localized: "Checking your library…")
        case "parsing": String(localized: "Reading the recipe…")
        case "saving": String(localized: "Saving…")
        default: String(localized: "Working on it…")
        }
    }
}
