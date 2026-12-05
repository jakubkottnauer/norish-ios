import SwiftUI

extension View {
    /// Keeps a list's rows to a readable width, centred, when the screen is much wider (iPad, the
    /// open iPhone Duo). On a phone it changes nothing.
    func readableWidth(_ maxWidth: CGFloat = ReadableWidth.standard) -> some View {
        modifier(ReadableWidth(maxWidth: maxWidth))
    }
}

struct ReadableWidth: ViewModifier {
    static let standard: CGFloat = 720
    let maxWidth: CGFloat
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, max(0, (width - maxWidth) / 2), for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
                if abs(new - width) >= 1 { width = new.rounded() }
            }
    }
}
