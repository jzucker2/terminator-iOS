import Foundation

/// Something iOS reported about the app through MetricKit (`MetricManager.diagnosticReports`):
/// a crash, a hang, too much CPU or disk writing, a slow launch. Kept as the app needs it rather
/// than as MetricKit's own types, which only exist on iOS 27, so the package's tests can make
/// them. Nothing in one is personal: versions, the phone's model, what went wrong, and where in
/// the app's code (binaries and offsets, no values).
public struct AppDiagnostic: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case crash, hang, cpuException, diskWriteException, launch, memoryException

        public var title: String {
            switch self {
            case .crash: "Crash"
            case .hang: "Hang"
            case .cpuException: "Too much CPU"
            case .diskWriteException: "Too much writing to disk"
            case .launch: "Slow launch"
            case .memoryException: "Too much memory"
            }
        }

        /// What "Send crash reports" sends: what a person would have reported themselves.
        public var isSentAutomatically: Bool { self == .crash || self == .hang }
    }

    /// A fact about it, as a bug report shows it: "Signal" "11 (SIGSEGV)".
    public struct Detail: Codable, Sendable, Equatable {
        public var label: String
        public var value: String

        public init(_ label: String, _ value: String) {
            self.label = label
            self.value = value
        }
    }

    /// The same for the same report, so one iOS hands over twice is kept and sent once.
    public var id: String
    public var kind: Kind
    /// The period iOS reports it for (a crash's is when it happened, about).
    public var start: Date
    public var end: Date
    /// The app's version that it happened in, "0.38.1 (46)".
    public var appVersion: String
    /// "iOS 27.1 (25B74)".
    public var system: String
    /// "iPhone18,1".
    public var device: String
    public var details: [Detail]
    /// Where in the app's code: each thread's frames, the thread it's about first.
    public var threads: [StackThread]

    public init(
        kind: Kind, start: Date, end: Date, appVersion: String, system: String, device: String,
        details: [Detail], threads: [StackThread]
    ) {
        self.kind = kind
        self.start = start
        self.end = end
        self.appVersion = appVersion
        self.system = system
        self.device = device
        self.details = details
        self.threads = Self.trimmed(threads)
        self.id = ""
        self.id = Self.makeID(self)
    }

    /// Frames kept: all of the thread it's about, up to ``framesKept``, and the start of the others.
    public static let framesKept = 256
    public static let otherFramesKept = 24
    public static let threadsKept = 16

    /// The thread it's about first, then at most ``threadsKept`` in all, each cut to fit.
    static func trimmed(_ threads: [StackThread]) -> [StackThread] {
        let ordered = threads.filter(\.attributed) + threads.filter { !$0.attributed }
        return ordered.prefix(threadsKept).map { thread in
            var thread = thread
            thread.frames = Array(thread.frames.prefix(thread.attributed ? framesKept : otherFramesKept))
            return thread
        }
    }

    /// A digest of everything in it (FNV-1a, 64 bits twice): stable across launches, unlike
    /// Swift's `Hasher`. Not a secret, only a name for it.
    static func makeID(_ diagnostic: AppDiagnostic) -> String {
        var text = "\(diagnostic.kind.rawValue)|\(diagnostic.start.timeIntervalSince1970)|\(diagnostic.end.timeIntervalSince1970)"
        text += "|\(diagnostic.appVersion)|\(diagnostic.system)|\(diagnostic.device)"
        for detail in diagnostic.details { text += "|\(detail.label)=\(detail.value)" }
        for thread in diagnostic.threads {
            text += "|t\(thread.attributed)"
            for frame in thread.frames { text += ",\(frame.binary ?? "?")+\(frame.offset ?? 0)@\(frame.depth)" }
        }
        let bytes = Array(text.utf8)
        return fnv1a(bytes, basis: 0xcbf2_9ce4_8422_2325) + fnv1a(bytes.reversed(), basis: 0x8422_2325_cbf2_9ce4)
    }

    static func fnv1a(_ bytes: some Sequence<UInt8>, basis: UInt64 = 0xcbf2_9ce4_8422_2325) -> String {
        var hash = basis
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}

/// One thread of a diagnostic's call stack.
public struct StackThread: Codable, Sendable, Equatable {
    /// Whether the report is about this thread (the one that crashed or hung).
    public var attributed: Bool
    /// As MetricKit's tree has them: its roots are where the thread was (the frame it crashed in,
    /// as a crash log's first), and each frame's callers follow, one `depth` deeper.
    public var frames: [StackFrame]

    public init(attributed: Bool, frames: [StackFrame]) {
        self.attributed = attributed
        self.frames = frames
    }
}

/// One frame: where in which binary. Symbols come from the build's dSYM, not the phone.
public struct StackFrame: Codable, Sendable, Equatable {
    /// "Terminator", "UIKitCore".
    public var binary: String?
    /// Into the binary's text segment: what `atos` turns into a function and line.
    public var offset: UInt64?
    public var address: UInt64?
    /// For a hang: how many of iOS's samples were in it.
    public var samples: Int?
    public var depth: Int

    public init(binary: String?, offset: UInt64?, address: UInt64?, samples: Int?, depth: Int) {
        self.binary = binary
        self.offset = offset
        self.address = address
        self.samples = samples
        self.depth = depth
    }

    /// `Terminator +0x1a2b3c (0x10234abcd)`, indented by its depth, with samples for a hang.
    var line: String {
        var out = String(repeating: " ", count: min(depth, 40)) + (binary ?? "?")
        if let offset { out += " +0x" + String(offset, radix: 16) }
        if let address { out += " (0x" + String(address, radix: 16) + ")" }
        if let samples, samples > 1 { out += " ×\(samples)" }
        return out
    }
}

/// A day of MetricKit's figures for the app (`MetricManager.metricReports`), the few a bug
/// report shows.
public struct DailyMetrics: Codable, Sendable, Equatable {
    public var start: Date
    public var end: Date
    /// "0.38.1 (46)": the latest version that day.
    public var appVersion: String
    /// Seconds from tapping the icon to the first frame, on average.
    public var launchTime: Double?
    /// Seconds to come back from the background, on average.
    public var resumeTime: Double?
    /// Hangs of a quarter of a second or more, and their average length in seconds.
    public var hangs: Int?
    public var hangTime: Double?
    public var peakMemoryBytes: Double?
    public var foregroundSeconds: Double?
    public var backgroundSeconds: Double?
    /// Ended by a crash: bad access, an illegal instruction, an abort.
    public var crashes: Int?
    /// Ended by iOS: a watchdog (too slow to launch or resume), memory or CPU limits, a file lock.
    public var terminations: Int?

    public init(start: Date, end: Date, appVersion: String) {
        self.start = start
        self.end = end
        self.appVersion = appVersion
    }
}

/// A histogram's bucket as MetricKit reports it, in seconds.
public struct HistogramBucket: Sendable, Equatable {
    public var lower: Double
    public var upper: Double
    public var count: Int

    public init(lower: Double, upper: Double, count: Int) {
        self.lower = lower
        self.upper = upper
        self.count = count
    }

    /// How many in all, or nil with none.
    public static func total(_ buckets: [HistogramBucket]) -> Int? {
        let total = buckets.reduce(0) { $0 + $1.count }
        return total > 0 ? total : nil
    }

    /// The average, taking each bucket's middle: MetricKit gives no finer figure.
    public static func mean(_ buckets: [HistogramBucket]) -> Double? {
        guard let total = total(buckets) else { return nil }
        return buckets.reduce(0) { $0 + Double($1.count) * ($1.lower + $1.upper) / 2 } / Double(total)
    }
}

/// The names behind a crash's numbers, as a crash log spells them.
public enum CrashNames {
    /// "11 (SIGSEGV)", or the number alone for one not listed.
    public static func signal(_ number: Int) -> String {
        let names = [
            1: "SIGHUP", 2: "SIGINT", 3: "SIGQUIT", 4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 7: "SIGEMT", 8: "SIGFPE",
            9: "SIGKILL", 10: "SIGBUS", 11: "SIGSEGV", 12: "SIGSYS", 13: "SIGPIPE", 14: "SIGALRM", 15: "SIGTERM"
        ]
        return names[number].map { "\(number) (\($0))" } ?? "\(number)"
    }

    /// The Mach exception, "1 (EXC_BAD_ACCESS)".
    public static func exception(_ number: Int) -> String {
        let names = [
            1: "EXC_BAD_ACCESS", 2: "EXC_BAD_INSTRUCTION", 3: "EXC_ARITHMETIC", 4: "EXC_EMULATION", 5: "EXC_SOFTWARE",
            6: "EXC_BREAKPOINT", 7: "EXC_SYSCALL", 8: "EXC_MACH_SYSCALL", 9: "EXC_RPC_ALERT", 10: "EXC_CRASH",
            11: "EXC_RESOURCE", 12: "EXC_GUARD", 13: "EXC_CORPSE_NOTIFY"
        ]
        return names[number].map { "\(number) (\($0))" } ?? "\(number)"
    }

    /// The short name, "EXC_BAD_ACCESS", for a summary; nil for one not listed.
    static func shortName(exception: String?, signal: String?) -> String? {
        // "1 (EXC_BAD_ACCESS)" → "EXC_BAD_ACCESS".
        let pick: (String?) -> String? = { text in
            guard let text, let open = text.firstRange(of: "("), text.hasSuffix(")") else { return nil }
            return String(text[open.upperBound...].dropLast())
        }
        let names = [pick(exception), pick(signal)].compactMap { $0 }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}
