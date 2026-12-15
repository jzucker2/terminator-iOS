import Foundation

/// A backend the app can point at. The login screen offers these, or any address typed in.
public struct ServerPreset: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public var name: String
    public var url: URL

    public init(name: String, url: URL) {
        self.name = name
        self.url = url
    }

    /// `make up` in the backend repo, seen from the simulator. A phone can't reach the Mac as
    /// `localhost`: type the Mac's LAN address instead (`http://192.168.1.20:8847`).
    public static let local = ServerPreset(name: "Local (simulator)", url: URL(string: "http://localhost:8847")!)

    /// The presets: `local`, plus any listed in Info.plist's `TerminatorServers`
    /// (`["Name|https://host"]`, set from `TERMINATOR_SERVERS` in an xcconfig).
    public static func all(bundle: Bundle = .main) -> [ServerPreset] {
        var presets = [local]
        let listed = bundle.object(forInfoDictionaryKey: "TerminatorServers") as? String ?? ""
        for entry in listed.split(separator: ",") {
            let parts = entry.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let url = normalizedURL(parts[1]) {
                presets.append(ServerPreset(name: parts[0], url: url))
            }
        }
        return presets
    }

    /// An address as typed: adds `https://` when there's no scheme, drops a trailing `/` and a
    /// pasted `/api/v1`. `nil` if it isn't an http(s) address.
    public static func normalizedURL(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if trimmed.hasSuffix("/\(APIClient.apiPrefix)") {
            trimmed.removeLast(APIClient.apiPrefix.count + 1)
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host() != nil else {
            return nil
        }
        return url
    }
}
