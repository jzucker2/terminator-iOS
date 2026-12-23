import SwiftUI
import TerminatorKit

struct LoginView: View {
    /// Where the server field is remembered (a QR code's login sets it too).
    static let serverKey = "serverURL"

    @Environment(AppModel.self) private var model
    @AppStorage(LoginView.serverKey) private var server = AppModel.defaultServer
    private let presets = ServerPreset.all()
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var reportingBug = false
    @State private var scanning = false
    @State private var typingCode = false
    /// An invite the scanner read, opened once its sheet has gone.
    @State private var scannedInvite: SignupLink?
    /// Who may sign up on the server in the field (nil: it can't be told, so sign-up is offered).
    @State private var signups: SignupPolicy?
    @FocusState private var focus: Field?

    private enum Field { case server, email, password }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "figure.run.circle.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(.tint)
                        Text("Your activities and health, synced with your terminator server.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section {
                    if presets.count > 1 {
                        Picker("Server", selection: $server) {
                            ForEach(presets) { preset in
                                Text(preset.name).tag(preset.url.absoluteString)
                            }
                            if !presets.contains(where: { $0.url.absoluteString == server }) {
                                Text("Other").tag(server)
                            }
                        }
                    }
                    TextField("Server address", text: $server)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .server)
                        .accessibilityIdentifier("login.server")
                } header: {
                    Text("Server")
                } footer: {
                    Text("Pick a server or type its address. From the simulator, a server started with `make up` "
                        + "is at \(AppModel.defaultServer); from a phone, use your Mac's network address, "
                        + "like http://192.168.1.20:8847.")
                }

                Section("Account") {
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .accessibilityIdentifier("login.email")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { Task { await logIn() } }
                        .accessibilityIdentifier("login.password")
                }

                if let message = shownMessage {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("login.error")
                    }
                }

                Section {
                    Button {
                        Task { await logIn() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy {
                                ProgressView()
                            } else {
                                Text("Log in").bold()
                            }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("login.submit")
                }
                signUpSection
                Section {
                    Button("Scan the QR code", systemImage: "qrcode.viewfinder") { scanning = true }
                        .accessibilityIdentifier("login.scan")
                    Button("Type the code", systemImage: "keyboard") { typingCode = true }
                        .accessibilityIdentifier("login.typeCode")
                } header: {
                    Text("Or log in with a QR code")
                } footer: {
                    Text("On the server, open Settings › Logins › Log in the phone app with a QR code. "
                        + "The Camera app can scan it too. A code works once, for 5 minutes.")
                }
                .disabled(busy)
                Section {
                    // Here too: trouble logging in is one of the likelier things to report. Not
                    // while logging in: a login that works replaces this screen, sheet and all.
                    Button("Report a bug…") { reportingBug = true }
                        .disabled(busy)
                        .accessibilityIdentifier("login.reportBug")
                }
            }
            .frame(maxWidth: 560)  // a readable column on iPad and in landscape
            .frame(maxWidth: .infinity)
            .navigationTitle("Terminator")
            .sheet(isPresented: $scanning, onDismiss: openScannedInvite) {
                QRScannerView { scanned in
                    switch scanned {
                    case let .login(pairing): Task { await logIn(pairing) }
                    case let .invite(invite): scannedInvite = invite
                    }
                }
            }
            .sheet(item: $model.signupStart) { start in
                SignUpSheet(start: start)
            }
            .task(id: server) {
                // Asked once the address has stopped changing, not at every key typed.
                signups = nil
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let answer = await model.signupPolicy(for: server)
                // An answer for an address since changed is the old server's: the new task asks.
                guard !Task.isCancelled else { return }
                signups = answer
            }
            .sheet(isPresented: $typingCode) {
                PairingCodeSheet(server: server)
            }
            .sheet(isPresented: $reportingBug) {
                BugReportView(login: LoginAttempt(server: server, error: shownMessage))
            }
        }
    }

    /// Sign-up, unless the server says it takes none (`GET /auth/signups`, the server's 0.76.0).
    @ViewBuilder private var signUpSection: some View {
        if signups == .closed {
            Section {
                Text("This server doesn't take sign-ups. Ask its admin for an account.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("login.signupsClosed")
            }
        } else {
            Section {
                Button("Create an account", systemImage: "person.badge.plus") {
                    model.signupStart = SignupStart(server: server)
                }
                .disabled(busy)
                .accessibilityIdentifier("login.signUp")
            } footer: {
                Text(signups == .invite
                    ? "This server takes sign-ups with an invite from its admin."
                    : "New to this server? Make an account here.")
            }
        }
    }

    private func openScannedInvite() {
        guard let invite = scannedInvite else { return }
        scannedInvite = nil
        model.loginMessage = nil
        model.signupStart = SignupStart(server: invite.server.absoluteString, inviteCode: invite.code)
    }

    /// Logging in from here, or from a link the Camera app opened: either way, wait.
    private var busy: Bool {
        isWorking || model.isLoggingIn
    }

    /// What the screen says went wrong: this login's error, or why the last session ended.
    /// A bug report from here carries the same.
    private var shownMessage: String? {
        error ?? model.loginMessage
    }

    private var canSubmit: Bool {
        !busy && !email.isEmpty && !password.isEmpty && !server.isEmpty
    }

    private func logIn(_ pairing: PairingLink) async {
        isWorking = true
        error = nil
        defer { isWorking = false }
        do {
            try await model.logIn(pairing: pairing)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func logIn() async {
        guard canSubmit else { return }
        isWorking = true
        error = nil
        defer { isWorking = false }
        do {
            try await model.logIn(server: server, email: email, password: password)
            password = ""
        } catch APIError.unauthorized {
            error = "Incorrect email or password."
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The code shown under the server's QR code, typed in when the camera won't do. Logs in to the
/// server in the login screen's field, which the user can change here.
struct PairingCodeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var server: String
    @State private var code = ""
    @State private var isWorking = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("K7Q2-M9XD-4TPA", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                        .submitLabel(.go)
                        .onSubmit { Task { await logIn() } }
                        .accessibilityIdentifier("pair.code")
                } header: {
                    Text("Code")
                } footer: {
                    Text("The 12 letters and digits under the QR code.")
                }
                Section("Server") {
                    TextField("Server address", text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("pair.server")
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("pair.error")
                }
            }
            .navigationTitle("Type the code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking || model.isLoggingIn {
                        ProgressView()
                    } else {
                        Button("Log in") { Task { await logIn() } }
                            .disabled(PairingLink.normalizedCode(code) == nil)
                            .accessibilityIdentifier("pair.submit")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func logIn() async {
        guard !isWorking, !model.isLoggingIn else { return }  // Return, then Log in: a code works once
        isWorking = true
        error = nil
        defer { isWorking = false }
        do {
            try await model.logIn(pairing: try PairingLink(server: server, code: code))
            dismiss()  // logged in: the login screen goes too
        } catch {
            self.error = error.localizedDescription
        }
    }
}
