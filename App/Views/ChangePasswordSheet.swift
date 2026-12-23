import SwiftUI
import TerminatorKit

/// Changes the password, from Settings › Account. Online only: it's never queued, since it
/// isn't safe to send twice.
struct ChangePasswordSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var isWorking = false
    @State private var error: String?

    /// What's wrong with what's typed, once there's a new password to check.
    private var problem: String? {
        guard !new.isEmpty, !confirmation.isEmpty else { return nil }
        return PasswordRules.problem(current: current, new: new, confirmation: confirmation)
    }

    private var canSave: Bool {
        !current.isEmpty && !new.isEmpty && !confirmation.isEmpty && problem == nil && !isWorking && !model.isOffline
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Current password") {
                    SecureField("Current password", text: $current)
                        .textContentType(.password)
                        .accessibilityIdentifier("changePassword.current")
                }
                Section {
                    SecureField("New password", text: $new)
                        .textContentType(.newPassword)
                        .accessibilityIdentifier("changePassword.new")
                    SecureField("New password again", text: $confirmation)
                        .textContentType(.newPassword)
                        .accessibilityIdentifier("changePassword.confirmation")
                } header: {
                    Text("New password")
                } footer: {
                    Text("At least \(PasswordRules.minLength) characters. This phone stays logged in; every other login "
                        + "ends: other phones, browsers and API tokens. API keys aren't affected.")
                }
                if let message = problem ?? error {
                    Text(message).foregroundStyle(.red)
                        .accessibilityIdentifier("changePassword.error")
                } else if model.isOffline {
                    Text("Changing your password needs a connection.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Change password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(!canSave)
                            .accessibilityIdentifier("changePassword.save")
                    }
                }
            }
            .interactiveDismissDisabled(isWorking)
        }
    }

    private func save() async {
        guard !isWorking else { return }
        // Until it closes: a second try would send the old password, which is wrong by then.
        isWorking = true
        error = nil
        do {
            try await model.changePassword(current: current, new: new)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            isWorking = false
        }
    }
}
