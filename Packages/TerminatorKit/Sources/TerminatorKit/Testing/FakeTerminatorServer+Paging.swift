import Foundation

// The lists the app pages through, as the server's 0.73.0 pages them (its services/paging.py):
// `GET /activities` with `next_cursor`, `GET /apple-health/measurements` with a `Link` header,
// both keyset cursors that start right after the last row whatever was added or deleted
// meanwhile; and `GET /apple-health/daily` by `until`. A cursor is opaque to the app: here it's
// the last row's time and id, as the server's, so tests can add rows between pages.
extension FakeTerminatorServer {
    func routeActivities(url: URL, state: inout State) throws -> (Int, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let limit = query.first { $0.name == "limit" }?.value.flatMap(Int.init) ?? 50
        let offset = query.first { $0.name == "offset" }?.value.flatMap(Int.init) ?? 0
        let cursor = query.first { $0.name == "cursor" }?.value
        if cursor != nil, offset > 0 {
            return (422, try encoder.encode(["detail": "Send cursor or offset, not both"]))
        }
        // The list's filters the app sends: sport types ("any of"), whether full details are
        // stored (`details`; none fetched counts as without, as an outdated version would), and
        // the start time's bounds (`after` inclusive, `before` not; with either, no start time is out).
        let sports = Set(query.filter { $0.name == "sport_type" }.compactMap(\.value))
        let details = query.first { $0.name == "details" }?.value.map { $0 == "true" }
        let after = query.first { $0.name == "after" }?.value.flatMap(Self.serverDate)
        let before = query.first { $0.name == "before" }?.value.flatMap(Self.serverDate)
        let matching = state.activities.filter { activity in
            if !sports.isEmpty, !sports.contains(ActivityFilter.sport(activity.sportType)) { return false }
            if let details, (activity.detailsFetchedAt != nil) != details { return false }
            if after != nil || before != nil {
                guard let start = activity.startDate else { return false }
                if let after, start < after { return false }
                if let before, start >= before { return false }
            }
            return true
        }
        // Newest first, activities without a start time last; the id orders those sharing a time.
        var sorted = matching.sorted { PageKey($0) > PageKey($1) }
        if let cursor {
            guard let after = PageKey(cursor: cursor) else {
                return (422, try encoder.encode(["detail": "Not a cursor this server gave"]))
            }
            sorted = sorted.filter { PageKey($0) < after }
        }
        let page = Array(sorted.dropFirst(offset).prefix(limit))
        let next = sorted.count > offset + page.count ? page.last.map { PageKey($0).cursor } : nil
        let items = page.map { Self.served($0, state: state) }
        return (200, try encoder.encode(ActivityPage(items: items, total: matching.count, nextCursor: next)))
    }

    /// The next page's address is in a `Link` header, so this answers with headers too.
    func routeMeasurements(url: URL, state: inout State) throws -> FakeAnswer {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = components?.queryItems ?? []
        let limit = query.first { $0.name == "limit" }?.value.flatMap(Int.init) ?? 500
        let kind = query.first { $0.name == "kind" }?.value
        var sorted = state.measurements.filter { kind == nil || $0.kind == kind }.sorted { PageKey($0) > PageKey($1) }
        if let cursor = query.first(where: { $0.name == "cursor" })?.value {
            guard let after = PageKey(cursor: cursor) else {
                return FakeAnswer(status: 422, body: try encoder.encode(["detail": "Not a cursor this server gave"]))
            }
            sorted = sorted.filter { PageKey($0) < after }
        }
        let page = Array(sorted.prefix(limit))
        var headers: [String: String] = [:]
        if sorted.count > page.count, let last = page.last {
            // As the server's `next_link`: this request's path and query, with the cursor.
            var next = URLComponents()
            next.path = url.path()
            next.queryItems = query.filter { $0.name != "cursor" } + [URLQueryItem(name: "cursor", value: PageKey(last).cursor)]
            headers["Link"] = "<\(next.string ?? "")>; rel=\"next\""
        }
        return FakeAnswer(status: 200, body: try encoder.encode(page), headers: headers)
    }

    func routeDays(url: URL, state: inout State) throws -> (Int, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let limit = query.first { $0.name == "limit" }?.value.flatMap(Int.init) ?? 366
        let until = query.first { $0.name == "until" }?.value.flatMap(DayKey.init(rawValue:))
        let days = state.days.filter { day in until.map { day.day <= $0 } ?? true }.sorted { $0.day > $1.day }
        return (200, try encoder.encode(Array(days.prefix(limit))))
    }
}

/// A fake answer: its status, body and headers.
struct FakeAnswer {
    var status: Int
    var body: Data?
    var headers: [String: String] = [:]
}

/// Where a row stands in a list newest first: its time (none sorts last) and id. The time is
/// kept as `Date` keeps it (since 2001): read back from seconds since 1970, it can be off by a
/// hair, and a page would start a row early or late.
private struct PageKey: Comparable {
    var time: Date?
    var id: String

    init(_ activity: ActivityDTO) {
        self.init(time: activity.startDate, id: activity.id.uuidString)
    }

    init(_ measurement: MeasurementDTO) {
        self.init(time: measurement.measuredAt, id: measurement.id.uuidString)
    }

    init(time: Date?, id: String) {
        self.time = time
        self.id = id
    }

    init?(cursor: String) {
        // Base64url without padding, as the server's.
        var base64 = cursor.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let text = String(data: data, encoding: .utf8) else { return nil }
        let parts = text.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil else { return nil }
        if parts[0].isEmpty {
            self.init(time: nil, id: String(parts[1]))
        } else {
            guard let seconds = Double(parts[0]) else { return nil }
            self.init(time: Date(timeIntervalSinceReferenceDate: seconds), id: String(parts[1]))
        }
    }

    var cursor: String {
        Data("\(time.map { String($0.timeIntervalSinceReferenceDate) } ?? "")|\(id)".utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        switch (lhs.time, rhs.time) {
        case let (left?, right?) where left != right: left < right
        case (nil, _?): true
        case (_?, nil): false
        default: lhs.id < rhs.id
        }
    }
}
