import Foundation

/// Who is signed in to which server, as one Keychain item.
///
/// The app and its Share extension are both entitled to the `dev.norish.shared` Keychain access
/// group, and it is the first group each lists, so an item written without naming a group lands
/// there and either of them can read it. That lets a recipe shared from Safari be imported
/// without opening the app.
nonisolated struct StoredSignIn: Codable, Equatable, Sendable {
    let server: URL
    let credential: Credential
}

enum SignInStore {
    private static let account = "signIn"

    static func load() -> StoredSignIn? {
        Keychain.read(account)
    }

    /// Says whether the sign-in was stored (the extensions and the next launch read it there).
    @discardableResult
    static func save(_ signIn: StoredSignIn) -> Bool {
        Keychain.write(signIn, account: account)
    }

    static func clear() {
        Keychain.delete(account)
    }
}
