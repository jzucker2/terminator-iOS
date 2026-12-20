import Foundation
import Testing
@testable import TerminatorKit

/// MetricKit's reports as the app keeps them: their ids, the store on disk, what's sent, and
/// the text bug reports get.
@Suite("MetricKit diagnostics")
struct AppDiagnosticTests {
    static let day: TimeInterval = 86_400
    let now = Date(timeIntervalSince1970: 1_797_000_000)

    func crash(endingDaysAgo days: Double = 1, signal: Int = 11, offset: UInt64 = 0x1a2b) -> AppDiagnostic {
        let end = now - days * Self.day
        return AppDiagnostic(
            kind: .crash, start: end - 3600, end: end, appVersion: "0.38.1 (46)", system: "iOS 27.1 (25B74)",
            device: "iPhone18,1",
            details: [.init("Exception", CrashNames.exception(1)), .init("Signal", CrashNames.signal(signal))],
            threads: [
                StackThread(attributed: false, frames: [
                    StackFrame(binary: "libsystem_kernel.dylib", offset: 8, address: nil, samples: nil, depth: 0)
                ]),
                StackThread(attributed: true, frames: [
                    StackFrame(binary: "Terminator", offset: offset, address: 0x1_0234_abcd, samples: nil, depth: 0),
                    StackFrame(binary: "UIKitCore", offset: 0x99, address: nil, samples: nil, depth: 1)
                ])
            ]
        )
    }

    func hang(endingDaysAgo days: Double = 1) -> AppDiagnostic {
        let end = now - days * Self.day
        return AppDiagnostic(
            kind: .hang, start: end - 3600, end: end, appVersion: "0.38.1 (46)", system: "iOS 27.1 (25B74)",
            device: "iPhone18,1", details: [.init("Hang", "6.2 s")], threads: []
        )
    }

    func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "diagnostics-\(UUID().uuidString)")
    }

    @Test func theSameReportHasTheSameIDAndAnotherDoesnt() {
        #expect(crash().id == crash().id)
        #expect(crash().id.count == 32)
        #expect(crash().id != crash(signal: 6).id)
        #expect(crash().id != crash(offset: 0x1a2c).id)
        #expect(AutomaticCrashReport.clientID(for: crash()).count <= 100)
    }

    @Test func theThreadItsAboutComesFirstAndLongStacksAreCut() {
        #expect(crash().threads.first?.attributed == true)
        let deep = (0..<400).map { StackFrame(binary: "Terminator", offset: UInt64($0), address: nil, samples: nil, depth: $0) }
        let others = (0..<30).map { _ in StackThread(attributed: false, frames: deep) }
        let diagnostic = AppDiagnostic(
            kind: .hang, start: now, end: now, appVersion: "1", system: "iOS", device: "iPhone",
            details: [], threads: others + [StackThread(attributed: true, frames: deep)]
        )
        #expect(diagnostic.threads.count == AppDiagnostic.threadsKept)
        #expect(diagnostic.threads[0].frames.count == AppDiagnostic.framesKept)
        #expect(diagnostic.threads[1].frames.count == AppDiagnostic.otherFramesKept)
    }

    @Test func theSameCrashHasTheSameSignatureOnAnyDayAndPhoneAndAnotherDoesnt() throws {
        let today = try #require(crash().signature(appBinary: "Terminator"))
        #expect(today.hasPrefix("v1:"))
        #expect(today.count == 19)
        #expect(FakeTerminatorServer.isValidSignature(today))
        #expect(crash(endingDaysAgo: 5).signature(appBinary: "Terminator") == today)  // another day: another id, same crash
        #expect(crash(endingDaysAgo: 5).id != crash().id)

        // Another phone and iOS: other load addresses and system offsets, the same place in the app.
        var elsewhere = crash()
        elsewhere.system = "iOS 27.2 (25C51)"
        elsewhere.device = "iPhone17,3"
        elsewhere.threads[0].frames[0].address = 0x1_9999_0000
        elsewhere.threads[0].frames[1].offset = 0x4242  // UIKitCore's, not the app's
        #expect(elsewhere.signature(appBinary: "Terminator") == today)

        #expect(crash(offset: 0x2b3c).signature(appBinary: "Terminator") != today)  // elsewhere in the app
        #expect(crash(signal: 6).signature(appBinary: "Terminator") != today)  // SIGABRT, not SIGSEGV
        #expect(hang().signature(appBinary: "Terminator") == nil)  // no frames to tell it by
    }

    @Test func crashNamesAreSpelledAsACrashLogDoes() {
        #expect(CrashNames.signal(11) == "11 (SIGSEGV)")
        #expect(CrashNames.signal(99) == "99")
        #expect(CrashNames.exception(1) == "1 (EXC_BAD_ACCESS)")
        #expect(crash().headline == "the app crashed (EXC_BAD_ACCESS, SIGSEGV)")
        #expect(hang().headline == "the app hung for 6.2 s")
    }

    @Test func aHistogramsAverageTakesEachBucketsMiddle() {
        let buckets = [HistogramBucket(lower: 0, upper: 1, count: 3), HistogramBucket(lower: 1, upper: 3, count: 1)]
        #expect(HistogramBucket.total(buckets) == 4)
        #expect(HistogramBucket.mean(buckets) == 0.875)  // (3 × 0.5 + 1 × 2) / 4
        #expect(HistogramBucket.mean([]) == nil)
        #expect(HistogramBucket.mean([HistogramBucket(lower: 0, upper: 1, count: 0)]) == nil)
    }

    @Test func theStoreKeepsEachOnceTheNewestAndAcrossLaunches() async {
        let folder = folder()
        let store = DiagnosticsStore(folder: folder)
        #expect(await store.add([crash(), crash()]).count == 1)
        #expect(await store.add([crash()]).isEmpty)  // handed over again
        for days in 2...30 { await store.add([crash(endingDaysAgo: Double(days))]) }
        let kept = await store.diagnostics
        #expect(kept.count == DiagnosticsStore.diagnosticsKept)
        #expect(kept.first?.id == crash().id)  // newest first
        await store.add(DailyMetrics(start: now - Self.day, end: now, appVersion: "0.38.1 (46)"))

        #expect(await store.sendsAutomatically == false)  // until turned on
        await store.setSendsAutomatically(true)

        let again = DiagnosticsStore(folder: folder)
        #expect(await again.diagnostics == kept)
        #expect(await again.metrics.count == 1)
        #expect(await again.sendsAutomatically)
    }

    @Test func aFileWithoutTheSwitchStillOpens() async throws {
        let folder = folder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"handled": ["x"]}"#.utf8).write(to: folder.appending(path: "metrickit.json"))
        let store = DiagnosticsStore(folder: folder)
        #expect(await store.sendsAutomatically == false)
        #expect(await store.diagnostics.isEmpty)
    }

    @Test func aFileThatCantBeReadYetIsntWrittenOverAndIsMergedOnceItCanBe() async throws {
        let folder = folder()
        let first = DiagnosticsStore(folder: folder)
        await first.add([crash(endingDaysAgo: 2)])
        await first.setSendsAutomatically(true)

        // Before the first unlock: the file is there but can't be read (a folder in its place here).
        let file = folder.appending(path: "metrickit.json")
        let aside = folder.appending(path: "aside.json")
        try FileManager.default.moveItem(at: file, to: aside)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let early = DiagnosticsStore(folder: folder)
        await early.add([crash()])
        await early.add(DailyMetrics(start: now, end: now, appVersion: "1"))
        #expect(await early.diagnostics.map(\.id) == [crash().id])
        #expect(await early.sendsAutomatically == false)  // not known yet

        // Unlocked: the file reads again, and what came meanwhile joins it.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: aside, to: file)
        #expect(await early.diagnostics.map(\.id) == [crash().id, crash(endingDaysAgo: 2).id])
        #expect(await early.sendsAutomatically)
        #expect(await early.metrics.count == 1)
        let again = DiagnosticsStore(folder: folder)
        #expect(await again.diagnostics.count == 2)
        #expect(await again.sendsAutomatically)
    }

    @Test func aSendAskedForWhileOneRunsIsntLost() async throws {
        let store = DiagnosticsStore(folder: folder())
        _ = try #require(await store.claimToSend(now: now))
        #expect(await store.finishSending() == false)  // nobody else asked
        _ = try #require(await store.claimToSend(now: now))
        #expect(await store.claimToSend(now: now) == nil)  // a crash came meanwhile
        #expect(await store.finishSending())  // so the first claims again
        #expect(await store.finishSending() == false)
    }

    @Test func aDaysFiguresReplaceThatDaysAndOnlyTwoWeeksAreKept() async {
        let store = DiagnosticsStore(folder: folder())
        for days in 0..<20 {
            await store.add(DailyMetrics(start: now - Double(days) * Self.day, end: now, appVersion: "1"))
        }
        var replacement = DailyMetrics(start: now, end: now, appVersion: "1")
        replacement.hangs = 2
        await store.add(replacement)
        let metrics = await store.metrics
        #expect(metrics.count == DiagnosticsStore.daysKept)
        #expect(metrics.first == replacement)
    }

    @Test func crashesAndHangsAreSentOnceRecentAndAFewADay() async throws {
        let store = DiagnosticsStore(folder: folder())
        let perDay = DiagnosticsStore.sentPerDay
        var slow = hang()
        slow.kind = .launch  // not one that's sent
        // A day's worth and one more, each a different crash, within the week; one too old; one not sent.
        let recent = (0...perDay).map { crash(endingDaysAgo: 1 + Double($0) * 0.25, offset: UInt64($0)) }
        await store.add(recent + [hang(endingDaysAgo: 9), slow])

        let first = try #require(await store.claimToSend(now: now))
        #expect(first.map(\.id) == recent.prefix(perDay).map(\.id))  // a day's worth, newest first; not the old one
        #expect(await store.claimToSend(now: now) == nil)  // while those are being sent
        for diagnostic in first { await store.markSent(diagnostic.id, at: now) }
        await store.finishSending()

        #expect(await store.claimToSend(now: now)?.isEmpty == true)  // today's are used
        await store.finishSending()
        let tomorrow = try #require(await store.claimToSend(now: now + Self.day))
        #expect(tomorrow.map(\.id) == [recent[perDay].id])  // the one left
        await store.markRefused(tomorrow[0].id)
        await store.finishSending()
        #expect(await store.claimToSend(now: now + 2 * Self.day)?.isEmpty == true)
    }

    @Test func aBugReportShowsTheLatestCrashAndTheLastDays() {
        var day = DailyMetrics(start: now - Self.day, end: now, appVersion: "0.38.1 (46)")
        day.launchTime = 0.42
        day.hangs = 2
        day.hangTime = 0.6
        day.peakMemoryBytes = 85_000_000
        day.foregroundSeconds = 720
        day.crashes = 1
        let section = MetricKitReport.section(diagnostics: [crash(), hang(endingDaysAgo: 2)], metrics: [day])
        let report = BugReport(
            sections: [section], appendix: MetricKitReport.appendix(diagnostics: [hang(), crash(endingDaysAgo: 2)])
        )
        let text = report.text(includingLogs: false)
        #expect(text.contains("## Crashes and performance (from iOS)"))
        #expect(text.contains("- Reports from iOS: 1 × crash, 1 × hang"))
        let day1 = AppDiagnostic.day(now - Self.day)
        #expect(text.contains("- Latest crash: \(day1), in 0.38.1 (46): Exception 1 (EXC_BAD_ACCESS), Signal 11 (SIGSEGV)"))
        #expect(text.contains("launch 0.42 s, 2 hangs (0.60 s on average), 1 crash, peak memory 85 MB, 12 min in the foreground"))
        // The latest crash, though a hang is newer: a crash is what's most wanted.
        #expect(text.contains("## The latest crash, as iOS reported it"))
        #expect(text.contains("Thread 0 (the one it's about):\nTerminator +0x1a2b (0x10234abcd)\n UIKitCore +0x99"))
        #expect(text.contains("(Logs not included.)"))

        let empty = MetricKitReport.section(diagnostics: [], metrics: [])
        #expect(empty.rows == [BugReport.Row("Reports from iOS", "none yet (iOS sends them about once a day)")])
        #expect(MetricKitReport.appendix(diagnostics: []) == nil)
    }

    @Test func anAutomaticReportHasTheFactsTheCrashAndNoLogs() {
        let facts = BugReport(
            sections: [BugReport.Section("App", [BugReport.Row("Version", "0.39.0 (47)")])],
            logs: [LogLine(date: now, category: "app", level: "notice", message: "a line")]
        )
        let upload = AutomaticCrashReport.upload(for: crash(), facts: facts, appBinary: "Terminator", now: now)
        let day1 = AppDiagnostic.day(now - Self.day)
        #expect(upload.summary == "Sent by the app: the app crashed (EXC_BAD_ACCESS, SIGSEGV) on \(day1), in 0.38.1 (46).")
        #expect(upload.clientID == "metrickit-\(crash().id)")
        #expect(upload.source == .crashReport)
        #expect(upload.signature == crash().signature(appBinary: "Terminator"))
        #expect(upload.appVersion == "0.38.1 (46)")  // the version it happened in
        #expect(upload.report.contains("- Version: 0.39.0 (47)"))
        #expect(upload.report.contains("## What iOS reported"))
        #expect(upload.report.contains("Terminator +0x1a2b"))
        #expect(!upload.report.contains("a line"))
        #expect(BugReportUpload.summaryFits(upload.summary))
    }
}
