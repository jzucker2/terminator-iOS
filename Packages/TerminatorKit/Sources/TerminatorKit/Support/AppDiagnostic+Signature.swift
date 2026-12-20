import Foundation

extension AppDiagnostic {
    /// Which crash or hang this is, the same each time it happens, on any day and any phone, so
    /// the server can show repeats as one (`POST /bug-reports`' `signature`, its 0.86.0). Not its
    /// ``id``, which is this report's and differs each time.
    ///
    /// `v1:` and a digest of: its kind; the crash's exception and signal; the binary of the frame
    /// it stopped in (by name: a system library's offsets change with each iOS version); and the
    /// first ``signatureFrames`` frames in the app's own code (`appBinary`), by offset, or the
    /// first frames of any binary when none are the app's. Never load addresses, which change each
    /// launch. A new build moves the app's offsets, so the same crash in two builds has two
    /// signatures. A change to the recipe changes the version, so its groups don't mix with v1's.
    ///
    /// Nil without frames: there's nothing to tell one crash from another by.
    public func signature(appBinary: String) -> String? {
        guard let thread = threads.first(where: \.attributed) ?? threads.first,
              let top = thread.frames.first else { return nil }
        let own = thread.frames.filter { $0.binary == appBinary }
        let picked = (own.isEmpty ? thread.frames : own).prefix(Self.signatureFrames)
        var text = "\(kind.rawValue)|\(CrashNames.shortName(exception: value(of: "Exception"), signal: value(of: "Signal")) ?? "")"
        text += "|\(top.binary ?? "?")"
        for frame in picked { text += "|\(frame.binary ?? "?")+\(frame.offset ?? 0)" }
        return "v1:" + Self.fnv1a(Array(text.utf8))
    }

    public static let signatureFrames = 5
}
