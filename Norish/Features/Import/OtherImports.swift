import PhotosUI
import SwiftUI
import UIKit

/// Takes a recipe as text — typed, pasted, or JSON-LD and YAML copied from elsewhere.
struct PasteImportSheet: View {
    @Environment(ImportModel.self) private var imports
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(imports.canReadPhotos
                     ? "Paste a recipe: its title, ingredients and steps. Norish sorts out which is which."
                     : "Paste recipe data (JSON-LD or YAML). Plain text needs AI, which is off on your server.")
                    .foregroundStyle(.secondary)

                TextEditor(text: $text)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .frame(maxHeight: .infinity)
                    .background(.background.secondary, in: .rect(cornerRadius: 20))
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(imports.canReadPhotos
                                 ? "Lemon pasta\n\n200 g spaghetti\n1 lemon\n…"
                                 : "{\"@type\": \"Recipe\", \"name\": …}")
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 17)
                                .padding(.vertical, 20)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityIdentifier("import-text")

                HStack {
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { text = first }
                    }
                    .buttonBorderShape(.capsule)
                    Spacer()
                }

                Button {
                    imports.start(.text(trimmed))
                    dismiss()
                } label: {
                    Text("Import recipe")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(trimmed.isEmpty)
            }
            .padding(24)
            .navigationTitle("Paste a recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                focused = true
            }
        }
    }
}

/// Photos of a recipe — a cookbook page, a handwritten card — prepared for the server's AI.
enum RecipePhotos {
    /// The server reads at most this many at once.
    static let limit = 10

    /// JPEGs no larger than the server needs to read text, in the order picked.
    static func load(_ items: [PhotosPickerItem]) async -> [Data] {
        var photos: [Data] = []
        for item in items.prefix(limit) {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let jpeg = jpeg(image) else { continue }
            photos.append(jpeg)
        }
        return photos
    }

    static func jpeg(_ image: UIImage, longestSide: CGFloat = 2400) -> Data? {
        let size = image.size
        let scale = min(1, longestSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }
}

/// Takes a photo with the camera, for a recipe on paper.
struct CameraPicker: UIViewControllerRepresentable {
    let take: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.take(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) { parent.dismiss() }
    }
}
