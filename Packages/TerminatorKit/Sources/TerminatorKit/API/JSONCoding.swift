import Foundation

/// JSON as the server speaks it. Keys are mapped explicitly in each DTO's `CodingKeys`.
public enum JSONCoding {
    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = ServerDate.parse(raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Not an ISO 8601 date: \(raw)"
                )
            }
            return date
        }
        return decoder
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

/// Parses the server's datetimes. Pydantic sends microseconds (`2026-12-07T18:02:11.123456Z`)
/// and sometimes `+00:00`; Foundation's ISO 8601 parser wants at most milliseconds, so the
/// fraction is trimmed (or padded) to three digits first. A time without an offset is read as UTC.
public enum ServerDate {
    public static func parse(_ raw: String) -> Date? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        guard text.contains("T") else { return nil }
        if !hasOffset(text) {
            text += "Z"
        }
        if let dot = text.firstIndex(of: ".") {
            var end = text.index(after: dot)
            while end < text.endIndex, text[end].isASCII, text[end].isNumber {
                end = text.index(after: end)
            }
            let digits = text[text.index(after: dot)..<end]
            let millis = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            text = String(text[..<dot]) + "." + millis + String(text[end...])
            return try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
        }
        return try? Date.ISO8601FormatStyle().parse(text)
    }

    private static func hasOffset(_ text: String) -> Bool {
        if text.hasSuffix("Z") || text.hasSuffix("z") { return true }
        let chars = Array(text)
        guard chars.count >= 6 else { return false }
        let sign = chars[chars.count - 6]
        return (sign == "+" || sign == "-") && chars[chars.count - 3] == ":"
    }
}

/// A calendar day as the server writes it, `yyyy-MM-dd`, in a given calendar's time zone. The
/// server's days are Gregorian whatever calendar the phone uses: read or written in a Buddhist or
/// Japanese one, "2026" would be a year of its era. So a day is always worked out in a Gregorian
/// calendar, and the calendar it's given lends only its time zone.
public struct DayKey: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: String

    public init?(rawValue: String) {
        let parts = rawValue.split(separator: "-")
        guard parts.count == 3, parts.allSatisfy({ Int($0) != nil }) else { return nil }
        self.rawValue = rawValue
    }

    public init(date: Date, calendar: Calendar = .current) {
        let parts = Self.gregorian(in: calendar).dateComponents([.year, .month, .day], from: date)
        rawValue = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Midnight starting this day, in `calendar`'s time zone.
    public func date(calendar: Calendar = .current) -> Date? {
        let parts = rawValue.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Self.gregorian(in: calendar).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// A Gregorian calendar in `calendar`'s time zone.
    private static func gregorian(in calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }

    public var description: String { rawValue }

    public static func < (lhs: DayKey, rhs: DayKey) -> Bool { lhs.rawValue < rhs.rawValue }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let key = DayKey(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a day: \(raw)")
        }
        self = key
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
