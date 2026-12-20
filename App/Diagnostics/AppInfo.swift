import Foundation
import UIKit

/// Facts about this build and this phone, for About and bug reports.
@MainActor
enum AppInfo {
    // The public repo: About links to it.
    static let repository = URL(string: "https://github.com/jzucker2/terminator-iOS")!  // swiftlint:disable:this force_unwrapping
    /// The app's docs site, built from docs/ and published on each merge to master (docs.yml).
    static let docsSite = URL(string: "https://jzucker2.github.io/terminator-iOS/")!  // swiftlint:disable:this force_unwrapping
    /// The server's docs site: what the app talks to, and how to run one.
    static let serverDocs = URL(string: "https://jzucker2.github.io/terminator/")!  // swiftlint:disable:this force_unwrapping

    static var version: String { info("CFBundleShortVersionString") ?? "?" }
    static var build: String { info("CFBundleVersion") ?? "?" }
    /// The git commit it was built from, stamped into Info.plist by a build phase (project.yml).
    /// Ends in "+" when the build had changes not committed.
    static var commit: String { info("TerminatorCommit") ?? "unknown" }

    static var configuration: String {
        #if DEBUG
        "Debug"
        #else
        "Release"
        #endif
    }

    static var system: String { "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)" }

    /// The model identifier (iPhone17,1), not the phone's name, which is often the owner's.
    static var deviceModel: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return "\(simulated) (simulator)"
        }
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: system.machine) { Array($0.prefix { $0 != 0 }) }
        return String(bytes: machine, encoding: .utf8) ?? "unknown"
    }

    static var releaseNotes: URL { repository.appending(path: "releases/tag/v\(version)") }
    /// The roadmap's page on the docs site, which shows it as GitHub does, checkboxes and all.
    static var roadmap: URL { docsSite.appending(path: "roadmap.html") }

    private static func info(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }
}
