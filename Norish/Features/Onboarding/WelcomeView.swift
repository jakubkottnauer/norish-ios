import SwiftUI

/// First run: find the household's server, then sign in to it with a password or an API key.
struct WelcomeView: View {
    @Environment(Session.self) private var session

    private enum Method: String, CaseIterable, Identifiable {
        case password, apiKey
        var id: Self { self }
        var label: LocalizedStringKey { self == .password ? "Password" : "API key" }
    }

    private enum Field { case server, email, password, apiKey }

    @State private var address = ""
    @State private var method = Method.password
    @State private var email = ""
    @State private var password = ""
    @State private var apiKey = ""
    @State private var serverVersion: String?
    @State private var isWorking = false
    @State private var error: String?
    @FocusState private var focus: Field?

    var body: some View {
        ZStack {
            WelcomeBackdrop()

            ScrollView {
                VStack(spacing: 28) {
                    header
                    form
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 48)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear { address = session.lastServerAddress }
    }

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: "fork.knife.circle.fill")
                .font(.system(size: 64))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .tint)
                .padding(18)
                .glassEffect(.regular.tint(.accentColor.opacity(0.25)), in: .circle)
            Text("Norish")
                .font(.system(size: 44, weight: .bold, design: .serif))
            Text("Your household's recipes, groceries and meal plan.")
                .font(.title3)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 24)
    }

    private var form: some View {
        GlassEffectContainer(spacing: 16) {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Server", systemImage: "server.rack")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("norish.example.com", text: $address)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { focus = method == .password ? .email : .apiKey }
                        .onChange(of: address) { serverVersion = nil }
                    if let serverVersion {
                        Label("Norish \(serverVersion)", systemImage: "checkmark.seal.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                            .transition(.opacity)
                    }
                }
                .padding(18)
                .glassEffect(.regular, in: .rect(cornerRadius: 24))

                VStack(spacing: 14) {
                    Picker("Sign in with", selection: $method.animation(.snappy)) {
                        ForEach(Method.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if method == .password {
                        TextField("Email", text: $email)
                            .textContentType(.username)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .email)
                            .submitLabel(.next)
                            .onSubmit { focus = .password }
                        Divider()
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .focused($focus, equals: .password)
                            .submitLabel(.go)
                            .onSubmit(signIn)
                    } else {
                        SecureField("API key", text: $apiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .apiKey)
                            .submitLabel(.go)
                            .onSubmit(signIn)
                        Text("Create one in Norish under Settings → API keys. Use this if your server signs in with OIDC, GitHub or Google.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(18)
                .glassEffect(.regular, in: .rect(cornerRadius: 24))

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Button(action: signIn) {
                    HStack {
                        if isWorking { ProgressView().tint(.white) }
                        Text("Sign in").font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(!canSubmit || isWorking)
                .accessibilityIdentifier("sign-in")
            }
        }
        .animation(.snappy, value: error)
        .animation(.snappy, value: serverVersion)
    }

    private var canSubmit: Bool {
        guard !address.isEmpty else { return false }
        return method == .password ? !email.isEmpty && !password.isEmpty : !apiKey.isEmpty
    }

    private func signIn() {
        guard canSubmit, !isWorking else { return }
        guard let server = ServerAddress.normalize(address) else {
            error = APIError.invalidServerAddress.localizedDescription
            return
        }
        focus = nil
        error = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let auth = AuthAPI(server: server)
                serverVersion = try await auth.health().version
                let credential: Credential = switch method {
                case .password: .sessionCookie(try await auth.signIn(email: email, password: password))
                case .apiKey: .apiKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                // Prove the credential works before keeping it.
                _ = try await NorishAPI(client: TRPCClient(server: server, credential: credential)).me()
                session.lastServerAddress = address
                withAnimation(.smooth) { session.signIn(server: server, credential: credential) }
            } catch APIError.unauthorized {
                error = method == .apiKey
                    ? String(localized: "The server didn't accept that API key.")
                    : APIError.unauthorized.localizedDescription
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Warm, slowly drifting colour behind the glass, so the welcome screen has something to refract.
private struct WelcomeBackdrop: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [Float(0.5 + 0.18 * sin(t / 3)), Float(0.5 + 0.12 * cos(t / 4))], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    .orange.opacity(0.55), .pink.opacity(0.35), .yellow.opacity(0.45),
                    .red.opacity(0.35), .orange.opacity(0.3), .mint.opacity(0.3),
                    .yellow.opacity(0.35), .green.opacity(0.3), .orange.opacity(0.45),
                ]
            )
        }
        .ignoresSafeArea()
        .background(Color(.systemBackground))
    }
}

#Preview {
    WelcomeView().environment(Session())
}
