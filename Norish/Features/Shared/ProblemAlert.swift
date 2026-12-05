import SwiftUI

extension View {
    /// Shows what an action couldn't do, in an alert, until it is dismissed.
    func problemAlert(_ problem: Binding<String?>, title: LocalizedStringKey = "Something went wrong") -> some View {
        alert(title, isPresented: Binding(get: { problem.wrappedValue != nil }, set: { if !$0 { problem.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem.wrappedValue ?? "")
        }
    }
}
