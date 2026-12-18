import SwiftUI
import TerminatorKit

/// Versions of the app and the server, this phone, and links to the project.
struct AboutView: View {
    @Environment(AppModel.self) private var model
    @State private var serverVersion: String?
    @State private var serverUnreachable = false
    @State private var serverTimeZone: String?
    @State private var timeZoneRead = false
    private let phoneTimeZone = TimeZone.current.identifier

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
                LabeledContent("Time zone") {
                    if let serverTimeZone {
                        Text(serverTimeZone)
                    } else if timeZoneRead {
                        Text("Couldn't reach it")
                    } else {
                        ProgressView()
                    }
                }
                .accessibilityIdentifier("about.serverTimeZone")
            }
            Section {
                LabeledContent("System", value: AppInfo.system)
                LabeledContent("Model", value: AppInfo.deviceModel)
                LabeledContent("Time zone", value: phoneTimeZone)
                    .accessibilityIdentifier("about.phoneTimeZone")
            } header: {
                Text("This phone")
            } footer: {
                if let serverTimeZone, TimeZone(identifier: serverTimeZone) != TimeZone(identifier: phoneTimeZone) {
                    Text("The server uses another time zone for you (Settings › Preferences). Home, the rotation and "
                        + "check-ins follow this phone's days; Totals, the check-in reminder and the server's web pages follow that one.")
                }
            }
            Section {
                Link("What's new in \(AppInfo.version)", destination: AppInfo.releaseNotes)
                Link("Roadmap", destination: AppInfo.roadmap)
                Link("Source code", destination: AppInfo.repository)
            }
        }
        .navigationTitle("About")
        .task {
            async let version = model.serverVersion()
            async let zone = model.serverTimeZone()
            serverVersion = await version
            serverUnreachable = serverVersion == nil
            serverTimeZone = await zone
            timeZoneRead = true
        }
    }
}
