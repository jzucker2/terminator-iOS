import Foundation

/// A route in Google's encoded polyline format, as Strava's `summary_polyline` sends it, decoded
/// as the server's web app decodes it (`decode_polyline` in its `app/web/charts.py`).
public enum RoutePolyline {
    public struct Point: Equatable, Sendable {
        public var latitude: Double
        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// The route's points, in order. A string cut short keeps the points before the cut, as the
    /// server does; one that isn't a polyline gives what it decodes to, or none.
    public static func decode(_ encoded: String) -> [Point] {
        let bytes = Array(encoded.utf8)
        var points: [Point] = []
        var index = 0
        var latitude = 0
        var longitude = 0
        while index < bytes.count {
            var deltas: [Int] = []
            for _ in 0..<2 {
                var shift = 0
                var result = 0
                while true {
                    guard index < bytes.count else { return points }
                    let byte = Int(bytes[index]) - 63
                    index += 1
                    // Past what a coordinate needs, or not a polyline's character: stop there.
                    guard byte >= 0, shift <= 30 else { return points }
                    result |= (byte & 0x1F) << shift
                    shift += 5
                    if byte < 0x20 { break }
                }
                deltas.append(result & 1 == 1 ? ~(result >> 1) : result >> 1)
            }
            latitude += deltas[0]
            longitude += deltas[1]
            points.append(Point(latitude: Double(latitude) / 1e5, longitude: Double(longitude) / 1e5))
        }
        return points
    }

    /// The route's outline, north up, keeping its proportions, as the web app draws it
    /// (`route_shape`): each point's x and y from 0 to 1 within the longer side, and the shape's
    /// width and height on the same scale. Nil without two points.
    public struct Shape: Equatable, Sendable {
        public var points: [(x: Double, y: Double)]
        public var width: Double
        public var height: Double

        public static func == (lhs: Shape, rhs: Shape) -> Bool {
            lhs.width == rhs.width && lhs.height == rhs.height
                && lhs.points.elementsEqual(rhs.points) { $0.x == $1.x && $0.y == $1.y }
        }
    }

    public static func shape(_ points: [Point]) -> Shape? {
        guard points.count >= 2 else { return nil }
        let middle = points.map(\.latitude).reduce(0, +) / Double(points.count) * .pi / 180
        // Equirectangular: fine at the scale of one activity.
        let projected = points.map { (x: $0.longitude * cos(middle), y: -$0.latitude) }
        let minX = projected.map(\.x).min() ?? 0, maxX = projected.map(\.x).max() ?? 0
        let minY = projected.map(\.y).min() ?? 0, maxY = projected.map(\.y).max() ?? 0
        let span = max(maxX - minX, maxY - minY, 1e-9)
        return Shape(
            points: projected.map { (x: ($0.x - minX) / span, y: ($0.y - minY) / span) },
            width: (maxX - minX) / span, height: (maxY - minY) / span
        )
    }
}
