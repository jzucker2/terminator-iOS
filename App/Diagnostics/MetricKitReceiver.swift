import Foundation
import MetricKit
import TerminatorKit

/// Listens for what iOS reports about the app through MetricKit (iOS 27's `MetricManager`):
/// diagnostics (a crash, a hang) as soon as iOS has them, usually at the next launch, and a
/// day's figures about once a day. Each goes to the ``AppModel`` as the package's records, which
/// keeps them for bug reports and sends crashes and hangs if the user asked.
@MainActor
enum MetricKitReceiver {
    /// Kept for as long as the app runs: its reports come only while it's alive.
    private static var manager: MetricManager?

    static func start(model: AppModel) {
        guard manager == nil else { return }
        let manager = MetricManager()
        self.manager = manager
        Task.detached(priority: .utility) { [weak model] in
            for await report in manager.diagnosticReports {
                let diagnostic = AppDiagnostic(report)
                await model?.received(diagnostic)
            }
        }
        Task.detached(priority: .utility) { [weak model] in
            for await report in manager.metricReports {
                let day = DailyMetrics(report)
                await model?.received(day)
            }
        }
    }
}

extension AppDiagnostic {
    /// What the app keeps of MetricKit's report. An Objective-C exception's message is left out:
    /// it can hold whatever the code put in it. Its name and class say what went wrong.
    nonisolated init(_ report: DiagnosticReport) {
        let environment = report.environment
        let version = "\(environment.applicationVersion) (\(environment.applicationBuildVersion))"
        let os = environment.osVersion
        let system = "\(os.platform) \(os.number) (\(os.buildNumber))"
        let parts = Self.parts(of: report.result)
        self.init(
            kind: parts.kind, start: report.timeRange.start, end: report.timeRange.end, appVersion: version, system: system,
            device: environment.deviceType, details: parts.details, threads: parts.tree.map(Self.threads) ?? []
        )
    }

    /// What a report is, its facts, and its call stack.
    private struct Parts {
        var kind: Kind
        var details: [Detail]
        var tree: CallStackTree?
    }

    nonisolated private static func parts(of result: DiagnosticResult) -> Parts {
        switch result {
        case .crash(let crash):
            return Parts(kind: .crash, details: crashDetails(crash), tree: crash.callStackTree)
        case .hang(let hang):
            return Parts(kind: .hang, details: [Detail("Hang", seconds(hang.hangDuration))], tree: hang.callStackTree)
        case .cpuException(let cpu):
            let details = [Detail("CPU time", seconds(cpu.totalCPUTime)), Detail("Over", seconds(cpu.totalSampledTime))]
            return Parts(kind: .cpuException, details: details, tree: cpu.callStackTree)
        case .diskWriteException(let disk):
            let megabytes = disk.totalBytesWritten.converted(to: .megabytes).value
            let written = Detail("Written", "\(Int(megabytes.rounded())) MB")
            return Parts(kind: .diskWriteException, details: [written], tree: disk.callStackTree)
        case .appLaunch(let launch):
            return Parts(kind: .launch, details: [Detail("Launch", seconds(launch.launchDuration))], tree: launch.callStackTree)
        case .memoryException(let memory):
            return Parts(kind: .memoryException, details: [], tree: memory.callStackTree)
        @unknown default:
            return Parts(kind: .crash, details: [Detail("Kind", "one this version of the app doesn't know")], tree: nil)
        }
    }

    nonisolated private static func crashDetails(_ crash: CrashDiagnostic) -> [Detail] {
        var details: [Detail] = []
        if let type = crash.exceptionType { details.append(Detail("Exception", CrashNames.exception(type))) }
        if let code = crash.exceptionCode { details.append(Detail("Exception code", "0x" + String(code, radix: 16))) }
        if let signal = crash.signal { details.append(Detail("Signal", CrashNames.signal(signal))) }
        if let category = crash.terminationCategory { details.append(Detail("Ended as", category.description)) }
        if let reason = crash.terminationReason { details.append(Detail("Reason", reason.description)) }
        if let exception = crash.exceptionReason {
            details.append(Detail("Objective-C exception", "\(exception.exceptionName) (\(exception.className))"))
        }
        return details
    }

    /// Each thread's frames in MetricKit's tree's order (its roots where the thread was, then their
    /// callers), each with its depth in the tree.
    nonisolated private static func threads(_ tree: CallStackTree) -> [StackThread] {
        tree.callStackThreads.map { thread in
            let limit = thread.threadAttributed == true ? framesKept : otherFramesKept
            var frames: [StackFrame] = []
            func walk(_ frame: CallStackFrame, depth: Int) {
                guard frames.count < limit else { return }
                frames.append(StackFrame(
                    binary: frame.binaryName(from: tree), offset: frame.offsetIntoBinaryTextSegment,
                    address: frame.address, samples: frame.sampleCount, depth: depth
                ))
                for sub in frame.subFrames { walk(sub, depth: depth + 1) }
            }
            for root in thread.rootFrames { walk(root, depth: 0) }
            return StackThread(attributed: thread.threadAttributed ?? false, frames: frames)
        }
    }

    nonisolated private static func seconds(_ duration: Measurement<UnitDuration>) -> String {
        let value = duration.converted(to: .seconds).value
        return value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0))) + " s"
    }
}

extension DailyMetrics {
    /// The few figures a bug report shows, from the whole day's entry.
    nonisolated init(_ report: MetricReport) {
        let environment = report.environment
        let version = environment.map { "\($0.latestApplicationVersion) (\($0.applicationBuildVersion))" } ?? "unknown"
        self.init(start: report.timeRange.start, end: report.timeRange.end, appVersion: version)
        let values = report.intervalEntries.isEmpty ? [] : report.intervalEntries.fullDayEntry.values
        for value in values {
            switch value {
            case .timeToFirstDraw(let launch): launchTime = HistogramBucket.mean(Self.buckets(launch.histogram))
            case .applicationResumeTime(let resume): resumeTime = HistogramBucket.mean(Self.buckets(resume.histogram))
            case .hangTime(let hang):
                hangs = HistogramBucket.total(Self.buckets(hang.histogram)) ?? 0
                hangTime = HistogramBucket.mean(Self.buckets(hang.histogram))
            case .peakMemory(let memory): peakMemoryBytes = memory.value.converted(to: .bytes).value
            case .totalForegroundTime(let time): foregroundSeconds = time.value.converted(to: .seconds).value
            case .totalBackgroundTime(let time): backgroundSeconds = time.value.converted(to: .seconds).value
            case .foregroundTermination(let ended):
                crashes = (crashes ?? 0) + ended.badAccessTerminationCount + ended.illegalInstructionTerminationCount
                    + ended.abnormalTerminationCount
                terminations = (terminations ?? 0) + ended.watchdogTerminationCount + ended.memoryLimitTerminationCount
            case .backgroundTermination(let ended):
                crashes = (crashes ?? 0) + ended.badAccessTerminationCount + ended.illegalInstructionTerminationCount
                    + ended.abnormalTerminationCount
                // Not the system's pressure: iOS ending a suspended app to make room is normal.
                terminations = (terminations ?? 0) + ended.watchdogTerminationCount + ended.memoryLimitTerminationCount
                    + ended.highCPUTerminationCount + ended.fileLockTerminationCount + ended.taskTimeoutTerminationCount
            default: break
            }
        }
    }

    nonisolated private static func buckets(_ histogram: Histogram<UnitDuration>) -> [HistogramBucket] {
        histogram.buckets.map {
            HistogramBucket(
                lower: $0.lowerBound.converted(to: .seconds).value, upper: $0.upperBound.converted(to: .seconds).value,
                count: $0.count
            )
        }
    }
}
