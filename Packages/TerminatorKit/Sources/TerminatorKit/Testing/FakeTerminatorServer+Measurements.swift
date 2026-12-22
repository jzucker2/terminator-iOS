import Foundation

// Adding a measurement by hand and deleting one, with the server's status codes. (Listing them
// is in `FakeTerminatorServer+Paging`, as its answer has a header.)
extension FakeTerminatorServer {
    func routeMeasurement(method: String, parts: [String], body: Data?, state: inout State) throws -> (Int, Data?) {
        switch (method, parts.count) {
        case ("POST", 2):
            return try addMeasurement(body: body, state: &state)
        case ("DELETE", 3):
            let before = state.measurements.count
            state.measurements.removeAll { $0.id.uuidString.lowercased() == parts[2] }
            return (state.measurements.count < before ? 204 : 404, nil)
        default:
            return (404, nil)
        }
    }

    private struct ClientID: Decodable {
        var client_id: String?  // swiftlint:disable:this identifier_name
    }

    private func addMeasurement(body: Data?, state: inout State) throws -> (Int, Data?) {
        let sent = try decoder.decode(NewMeasurement.self, from: body ?? Data())
        let clientID = try decoder.decode(ClientID.self, from: body ?? Data()).client_id
        // Seen before: that one as it is, whatever the rest says.
        if let clientID, let stored = state.measurements.first(where: { $0.clientID == clientID }) {
            return (200, try encoder.encode(stored))
        }
        guard sent.kind.storedRange.contains(sent.storedValue) else {
            // The server's words, which quote the value.
            let detail = "\(sent.kind.label) of \(sent.value) \(sent.unit) is outside the sensible range."
            return (422, try encoder.encode(["detail": detail]))
        }
        let made = MeasurementDTO(
            id: UUID(), kind: sent.kind.rawValue, value: sent.storedValue, unit: sent.kind.storedUnit,
            measuredAt: sent.measuredAt, source: "manual", sourceName: nil, sampleID: nil, clientID: clientID
        )
        state.measurements.append(made)
        return (201, try encoder.encode(made))
    }
}
