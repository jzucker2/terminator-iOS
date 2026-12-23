import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites.SyncTests {
    private var waist: NewMeasurement { NewMeasurement(kind: .waist, value: 80, unit: "cm", measuredAt: clock.now()) }

    private func measurement(_ id: UUID) throws -> CachedMeasurement? {
        try fetch(CachedMeasurement.self).first { $0.localID == id }
    }

    private func stored(_ id: UUID) -> [MeasurementDTO] {
        server.withState { $0.measurements.filter { $0.clientID == id.uuidString } }
    }

    @Test func aMeasurementAddedOfflineShowsAtOnceAndIsSentLater() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.isOffline = true
        let id = try await engine.addMeasurement(waist)
        await engine.sync()
        let row = try #require(try measurement(id))
        #expect(row.syncState == .pendingCreate)
        #expect(row.value == 0.8)
        #expect(row.source == "manual")

        server.isOffline = false
        await engine.sync()
        #expect(stored(id).map(\.value) == [0.8])
        let sent = try #require(try measurement(id))
        #expect(sent.syncState == .synced)
        #expect(sent.remoteID == stored(id).first?.id)
        #expect(try fetch(PendingOperation.self).isEmpty)
        await engine.sync(.everything)
        #expect(try fetch(CachedMeasurement.self).count == 3)
    }

    /// Stored, and the answer lost: a pull finds it by its client id, and sending it again
    /// stores nothing more.
    @Test func aMeasurementWhoseAnswerWasLostIsntAddedTwice() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let id = try await engine.store.addMeasurement(waist, now: clock.now())
        let copy = MeasurementDTO(
            id: UUID(), kind: "waist", value: 0.8, unit: "m", measuredAt: clock.now(), source: "manual", sourceName: nil,
            sampleID: nil, clientID: id.uuidString
        )
        server.withState { $0.measurements.append(copy) }
        try await engine.store.applyMeasurements(server.withState { $0.measurements }, complete: true)
        #expect(try fetch(CachedMeasurement.self).count == 3)
        #expect(try measurement(id)?.remoteID == copy.id)

        await engine.sync()
        #expect(stored(id).count == 1)
        #expect(try fetch(CachedMeasurement.self).count == 3)
        #expect(try measurement(id)?.syncState == .synced)
    }

    /// Save tapped twice, before or after the first was sent.
    @Test(arguments: [false, true]) func aMeasurementSavedTwiceIsAddedOnce(sentBetween: Bool) async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let id = UUID()
        server.isOffline = !sentBetween
        for _ in 0..<2 {
            try await engine.addMeasurement(waist, localID: id)
            await engine.sync()
        }
        #expect(try fetch(PendingOperation.self).count == (sentBetween ? 0 : 1))
        server.isOffline = false
        await engine.sync()
        #expect(stored(id).count == 1)
        #expect(try fetch(CachedMeasurement.self).count == 3)
        #expect(try measurement(id)?.syncState == .synced)
    }

    @Test func aMeasurementTheServerRefusesGoesAndIsReported() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        server.withState { $0.failingRoutes["POST apple-health/measurements"] = 422 }
        let id = try await engine.store.addMeasurement(waist, now: clock.now())
        await engine.sync()
        #expect(try measurement(id) == nil)
        #expect(try fetch(PendingOperation.self).isEmpty)
        #expect(try fetch(SyncIssue.self).first?.message.hasPrefix("Couldn't add a measurement") == true)
    }

    @Test func aMeasurementOutOfRangeIsntQueued() async throws {
        let engine = try await makeEngine()
        let tall = NewMeasurement(kind: .waist, value: 900, unit: "cm", measuredAt: clock.now())
        await #expect(throws: NewMeasurement.Problem.self) { try await engine.addMeasurement(tall) }
        #expect(try fetch(PendingOperation.self).isEmpty)
        #expect(try fetch(CachedMeasurement.self).isEmpty)
    }

    @Test func aMeasurementDeletedBeforeItWasSentIsNeverSent() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let id = try await engine.store.addMeasurement(waist, now: clock.now())
        try await engine.store.deleteMeasurement(localID: id)
        #expect(try measurement(id) == nil)
        #expect(try fetch(PendingOperation.self).isEmpty)
        await engine.sync()
        #expect(!server.requests.contains("POST apple-health/measurements"))
    }

    @Test func aMeasurementDeletedWhileItsBeingSentIsDeletedThereToo() async throws {
        let engine = try await makeEngine()
        await engine.sync()
        let id = try await engine.store.addMeasurement(waist, now: clock.now())
        server.gate.hold("POST apple-health/measurements")
        let sending = Task { await engine.sync() }
        await server.gate.arrival(of: "POST apple-health/measurements")
        try await engine.store.deleteMeasurement(localID: id)
        #expect(try measurement(id)?.syncState == .pendingDelete)
        server.gate.release("POST apple-health/measurements")
        _ = await sending.value
        await engine.sync()
        #expect(stored(id).isEmpty)
        #expect(try measurement(id) == nil)
        #expect(try fetch(PendingOperation.self).isEmpty)
        #expect(try fetch(SyncIssue.self).isEmpty)
    }

    /// A delete queued by an earlier version of the app, whose server id was never missing.
    @Test func aDeleteQueuedBeforeStillDecodes() throws {
        let local = UUID(), remote = UUID()
        let old = #"{"deleteMeasurement":{"localID":"\#(local.uuidString)","remoteID":"\#(remote.uuidString)"}}"#
        let operation = try JSONCoding.makeDecoder().decode(OutboxOperation.self, from: Data(old.utf8))
        #expect(operation == .deleteMeasurement(localID: local, remoteID: remote))
    }
}
