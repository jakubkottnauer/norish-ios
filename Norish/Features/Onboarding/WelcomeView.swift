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
    @State private var providers: AuthProviders?
    @State private var unreachable = false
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
        .onAppear {
            address = session.lastServerAddress
            #if DEBUG
            if let dev = DebugLaunch.serverAddress, DebugLaunch.providerSignIn { address = dev }
            #endif
        }
        .task(id: address) { await discover() }
        #if DEBUG
        .task(id: providers) {
            if DebugLaunch.providerSignIn, let provider = providers?.browserProviders.first { signIn(with: provider) }
        }
        #endif
    }

    private var header: some View {
        VStack(spacing: 14) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                // The glyph image keeps Android's safe-zone margin, so it is drawn larger than it reads.
                .frame(width: 104, height: 104)
                .foregroundStyle(.tint)
                .padding(4)
                .glassEffect(.regular, in: .circle)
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
                        .onChange(of: address) { serverVersion = nil; providers = nil; unreachable = false }
                    if unreachable && serverVersion == nil {
                        Label("Can't reach this server yet. Check the address, your network, and Local Network access in Settings.", systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .transition(.opacity)
                    }
                    if let serverVersion {
                        Label("Norish \(serverVersion)", systemImage: "checkmark.seal.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                            .transition(.opacity)
                    }
                }
                .padding(18)
                .glassEffect(.regular, in: .rect(cornerRadius: 24))

                if passwordAllowed { credentialsCard }

                if let browser = providers?.browserProviders, !browser.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(browser) { provider in
                            Button { signIn(with: provider) } label: {
                                Label("Continue with \(provider.name)", systemImage: Self.symbol(for: provider.id))
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.large)
                            .disabled(isWorking)
                            .accessibilityIdentifier("provider-\(provider.id)")
                        }
                    }
                    .transition(.opacity)
                }

                if !passwordAllowed { apiKeyCard }

                errorAndSubmit
            }
        }
        .animation(.snappy, value: error)
        .animation(.snappy, value: serverVersion)
        .animation(.snappy, value: unreachable)
        .animation(.snappy, value: providers)
    }

    /// Password sign-in shows unless the server says it is off.
    private var passwordAllowed: Bool { providers?.passwordAuthEnabled ?? true }

    private var apiKeyCard: some View {
        VStack(spacing: 14) {
            SecureField("API key", text: $apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .apiKey)
                .submitLabel(.go)
                .onSubmit(signIn)
            Text("Or sign in with an API key from Norish's Settings → API keys.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .onAppear { method = .apiKey }
    }

    private var credentialsCard: some View {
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
    }

    private var errorAndSubmit: some View {
        VStack(spacing: 16) {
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

    static func symbol(for provider: String) -> String {
        switch provider {
        case "github": "chevron.left.forwardslash.chevron.right"
        case "google": "globe"
        default: "person.badge.key"
        }
    }

    /// Once the address stops changing, checks it is a Norish server and reads its sign-in methods.
    ///
    /// Keeps trying until it gets an answer: the first request to a server on the local network fails
    /// while iOS asks for Local Network access, and a phone may join the right network later.
    private func discover() async {
        guard let server = ServerAddress.normalize(address) else { return }
        try? await Task.sleep(for: .milliseconds(500))
        let auth = AuthAPI(server: server)
        var attempt = 0
        while !Task.isCancelled {
            if serverVersion == nil, let health = try? await auth.health() {
                serverVersion = health.version
                unreachable = false
            }
            if serverVersion != nil, let found = try? await auth.providers() {
                providers = found
                return
            }
            attempt += 1
            if attempt >= 2 { unreachable = true }
            try? await Task.sleep(for: .seconds(min(10, attempt * 2)))
        }
    }

    private func signIn(with provider: AuthProviders.Provider) {
        guard let server = ServerAddress.normalize(address), !isWorking else { return }
        focus = nil
        error = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let cookie = try await ProviderSignIn(server: server).signIn(provider: provider)
                let credential = Credential.sessionCookie(cookie)
                _ = try await NorishAPI(client: TRPCClient(server: server, credential: credential)).me()
                session.lastServerAddress = address
                withAnimation(.smooth) { session.signIn(server: server, credential: credential) }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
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

/// Slowly drifting colour behind the glass, so the welcome screen has something to refract.
private struct WelcomeBackdrop: View {
    static let cream = Color(red: 0.98, green: 0.96, blue: 0.91)
    static let sage = Color(red: 0.78, green: 0.86, blue: 0.76)
    static let leaf = Color(red: 0.42, green: 0.66, blue: 0.48)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The drift takes many seconds per cycle, so 15 frames a second look the same as 30 under
    // the glass, at half the redraws; with Reduce Motion it holds still.
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [Float(0.5 + 0.18 * sin(t / 3)), Float(0.5 + 0.12 * cos(t / 4))], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                // Norish's cream and greens (the brand mark is #336640 on cream).
                colors: [
                    Self.cream, Self.sage, Self.cream,
                    Self.sage.opacity(0.8), Self.leaf, Self.cream,
                    Self.leaf.opacity(0.7), Self.cream, Self.sage,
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
