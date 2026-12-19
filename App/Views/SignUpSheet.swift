import SwiftUI
import TerminatorKit

/// Makes an account on a server, then logs in to it (the server's 0.76.0, its `docs/accounts.md`,
/// "Signing up in the app"). Opened from the login screen, or by an invite with its server and
/// code filled in.
struct SignUpSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var server: String
    @State private var inviteCode: String
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    /// Who may sign up on the server in the field; nil: it can't be told yet.
    @State private var signups: SignupPolicy?
    @State private var isWorking = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case name, email, password, code }

    /// The server's limits for a password (`UserCreate`).
    static let passwordLengths = 8...128

    init(start: SignupStart) {
        _server = State(initialValue: start.server)
        _inviteCode = State(initialValue: start.inviteCode)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("Server address", text: $server)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("signup.server")
                }
                if signups == .closed {
                    Section {
                        Label("This server doesn't take sign-ups. Ask its admin for an account.", systemImage: "lock")
                            .accessibilityIdentifier("signup.closed")
                    }
                } else {
                    accountSection
                    if signups != .open {
                        inviteSection
                    }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("signup.error")
                    }
                }
            }
            .navigationTitle("Create an account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("Sign up") { Task { await signUp() } }
                            .disabled(!canSubmit)
                            .accessibilityIdentifier("signup.submit")
                    }
                }
            }
            .task(id: server) {
                // Another server's answer doesn't hold for this one: can't tell until it says.
                signups = nil
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let answer = await model.signupPolicy(for: server)
                // An answer for an address since changed is the old server's: the new task asks.
                guard !Task.isCancelled else { return }
                signups = answer
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private var accountSection: some View {
        Section {
            TextField("Name (optional)", text: $name)
                .textContentType(.name)
                .focused($focus, equals: .name)
                .submitLabel(.next)
                .onSubmit { focus = .email }
                .accessibilityIdentifier("signup.name")
            TextField("Email", text: $email)
                .keyboardType(.emailAddress)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .email)
                .submitLabel(.next)
                .onSubmit { focus = .password }
                .accessibilityIdentifier("signup.email")
            SecureField("Password", text: $password)
                // A new password, so iOS offers a strong one and saves it. Not in UI tests: its
                // offer comes up over the field mid-typing (there's nobody to accept it).
                .textContentType(AppConfiguration.isUITesting ? .password : .newPassword)
                .focused($focus, equals: .password)
                .submitLabel(.go)
                .onSubmit { Task { await signUp() } }
                .accessibilityIdentifier("signup.password")
        } header: {
            Text("Account")
        } footer: {
            Text("A password of 8 to 128 characters. You'll log in with this email and password.")
        }
    }

    private var inviteSection: some View {
        Section {
            TextField(signups == .invite ? "Invite code" : "Invite code (if you have one)", text: $inviteCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body.monospaced())
                .focused($focus, equals: .code)
                .accessibilityIdentifier("signup.code")
        } header: {
            Text("Invite")
        } footer: {
            Text(signups == .invite
                ? "This server takes sign-ups only with an invite code from its admin. A code works once."
                : "Some servers take sign-ups only with an invite from their admin.")
        }
    }

    private var busy: Bool {
        isWorking || model.isLoggingIn
    }

    private var canSubmit: Bool {
        !busy && signups != .closed && !server.isEmpty && !email.isEmpty
            && Self.passwordLengths.contains(password.count)
            && (signups != .invite || !inviteCode.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func signUp() async {
        guard canSubmit else { return }
        isWorking = true
        error = nil
        defer { isWorking = false }
        do {
            try await model.signUp(server: server, email: email, password: password, name: name, inviteCode: inviteCode)
            // Logged in: the login screen goes, and this sheet with it.
        } catch {
            self.error = error.localizedDescription
        }
    }
}
