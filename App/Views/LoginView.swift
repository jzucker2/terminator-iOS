import SwiftUI
import TerminatorKit

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("serverURL") private var server = AppModel.defaultServer
    private let presets = ServerPreset.all()
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var reportingBug = false
    @FocusState private var focus: Field?

    private enum Field { case server, email, password }

    var body: some View {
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
                            if isWorking {
                                ProgressView()
                            } else {
                                Text("Log in").bold()
                            }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("login.submit")
                } footer: {
                    Text("Make an account on the server's web page first.")
                }
                Section {
                    // Here too: trouble logging in is one of the likelier things to report. Not
                    // while logging in: a login that works replaces this screen, sheet and all.
                    Button("Report a bug…") { reportingBug = true }
                        .disabled(isWorking)
                        .accessibilityIdentifier("login.reportBug")
                }
            }
            .frame(maxWidth: 560)  // a readable column on iPad and in landscape
            .frame(maxWidth: .infinity)
            .navigationTitle("Terminator")
            .sheet(isPresented: $reportingBug) {
                BugReportView(login: LoginAttempt(server: server, error: shownMessage))
            }
        }
    }

    /// What the screen says went wrong: this login's error, or why the last session ended.
    /// A bug report from here carries the same.
    private var shownMessage: String? {
        error ?? model.loginMessage
    }

    private var canSubmit: Bool {
        !isWorking && !email.isEmpty && !password.isEmpty && !server.isEmpty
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
