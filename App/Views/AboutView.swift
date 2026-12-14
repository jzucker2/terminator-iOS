import SwiftUI
import TerminatorKit

/// Versions of the app and the server, this phone, and links to the project.
struct AboutView: View {
    @Environment(AppModel.self) private var model
    @State private var serverVersion: String?
    @State private var serverUnreachable = false

    var body: some View {
        Form {
            Section("App") {
                LabeledContent("Version", value: AppInfo.version)
                LabeledContent("Build", value: "\(AppInfo.build) (\(AppInfo.configuration))")
                LabeledContent("Commit", value: AppInfo.commit)
                    .textSelection(.enabled)
            }
            Section("Server") {
                LabeledContent("Address", value: model.serverURL?.absoluteString ?? "…")
                LabeledContent("Version") {
                    if let serverVersion {
                        Text(serverVersion)
                    } else if serverUnreachable {
                        Text("Couldn't reach it")
                    } else {
                        ProgressView()
                    }
                }
                .accessibilityIdentifier("about.serverVersion")
            }
            Section("This phone") {
                LabeledContent("System", value: AppInfo.system)
                LabeledContent("Model", value: AppInfo.deviceModel)
            }
            Section {
                Link("What's new in \(AppInfo.version)", destination: AppInfo.releaseNotes)
                Link("Roadmap", destination: AppInfo.roadmap)
                Link("Source code", destination: AppInfo.repository)
            }
        }
        .navigationTitle("About")
        .task {
            serverVersion = await model.serverVersion()
            serverUnreachable = serverVersion == nil
        }
    }
}
