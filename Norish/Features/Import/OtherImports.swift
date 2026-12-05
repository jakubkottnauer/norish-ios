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

extension RecipePhotos {
    /// The photos picked, as JPEGs in the order picked. Each is read from its file and scaled down
    /// before the next is loaded, so the full-size originals never pile up in memory.
    static func load(_ items: [PhotosPickerItem]) async -> [Data] {
        var photos: [Data] = []
        for item in items.prefix(limit) {
            if let photo = try? await item.loadTransferable(type: PickedPhoto.self) { photos.append(photo.jpeg) }
        }
        return photos
    }

    /// A picked photo, received as a file and made into a JPEG while the file is still there.
    nonisolated struct PickedPhoto: Transferable {
        let jpeg: Data

        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .image) { received in
                guard let jpeg = RecipePhotos.jpeg(contentsOf: received.file) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return PickedPhoto(jpeg: jpeg)
            }
        }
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
