import MapKit
import SwiftUI
import TerminatorKit

/// An activity's route (Strava's `summary_polyline`, the server's on every activity): on Apple's
/// map, or as the web app draws it, its outline alone, north up. The map needs the network for its
/// tiles, so offline only the outline shows. Garmin asks for its attribution beside data from its
/// devices, so it's under the route as well as at the page's foot.
struct ActivityRouteSection: View {
    let polyline: String
    let attribution: String?
    @Environment(AppModel.self) private var model
    @AppStorage("activity.routeStyle") private var style = Style.map

    enum Style: String, CaseIterable, Identifiable {
        case map, shape
        var id: Self { self }
        var title: String {
            switch self {
            case .map: "Map"
            case .shape: "Shape"
            }
        }
    }

    var body: some View {
        let points = RoutePolyline.decode(polyline)
        if let shape = RoutePolyline.shape(points) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Route")
                        .font(.headline)
                    Spacer()
                    Picker("Show the route as", selection: $style) {
                        ForEach(Style.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .disabled(model.isOffline)
                    .accessibilityIdentifier("activity.routeStyle")
                }
                Group {
                    if style == .map && !model.isOffline {
                        RouteMap(points: points)
                    } else {
                        RouteShape(shape: shape)
                    }
                }
                .accessibilityIdentifier("activity.route")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 12) {
                        Label { Text("Start") } icon: { Dot(color: .green) }
                        Label { Text("Finish") } icon: { Dot(color: .red, ring: true) }
                        if style == .shape || model.isOffline {
                            Text("North up")
                        }
                    }
                    if model.isOffline && style == .map {
                        Text("The map needs the network; this is the route's shape.")
                    }
                    if let attribution {
                        Text(attribution)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// The route on Apple's map, framed to fit, with its start and finish. It doesn't move: a map
/// inside the page's scroll would take the drag meant for the page.
private struct RouteMap: View {
    let points: [RoutePolyline.Point]

    var body: some View {
        let coordinates = points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        Map(initialPosition: .region(Self.region(points)), interactionModes: []) {
            // Geodesic, so a route across the ±180° meridian takes the short way round.
            MapPolyline(coordinates: coordinates, contourStyle: .geodesic)
                .stroke(.orange, lineWidth: 4)
            // The finish a ring and the start a dot drawn after it, so a loop's, at the same
            // place, shows both.
            if let finish = coordinates.last {
                Annotation("Finish", coordinate: finish) { Dot(color: .red, size: 18, ring: true) }
                    .annotationTitles(.hidden)
            }
            if let start = coordinates.first {
                Annotation("Start", coordinate: start) { Dot(color: .green, size: 10) }
                    .annotationTitles(.hidden)
            }
        }
        .frame(height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("Map of the route")
    }

    /// The route's bounds, with a margin so it doesn't touch the edges. From its continuous
    /// longitudes, so a route across the ±180° meridian frames itself rather than the world.
    static func region(_ points: [RoutePolyline.Point]) -> MKCoordinateRegion {
        let points = RoutePolyline.continuous(points)
        let latitudes = points.map(\.latitude), longitudes = points.map(\.longitude)
        let minLat = latitudes.min() ?? 0, maxLat = latitudes.max() ?? 0
        let minLon = longitudes.min() ?? 0, maxLon = longitudes.max() ?? 0
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2, longitude: RoutePolyline.wrapped(longitude: (minLon + maxLon) / 2)
        )
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(
                latitudeDelta: max((maxLat - minLat) * 1.4, 0.002), longitudeDelta: max((maxLon - minLon) * 1.4, 0.002)
            )
        )
    }
}

/// The route's outline, north up, keeping its proportions, as the web app's activity page draws
/// it: needs nothing from the network.
private struct RouteShape: View {
    let shape: RoutePolyline.Shape

    var body: some View {
        // A route that runs straight east-west or north-south would be a line with no height.
        let aspect = max(shape.width, 0.2) / max(shape.height, 0.2)
        GeometryReader { geometry in
            let inset: CGFloat = 12
            let scale = min(
                (geometry.size.width - 2 * inset) / max(shape.width, 0.2),
                (geometry.size.height - 2 * inset) / max(shape.height, 0.2)
            )
            let offsetX = (geometry.size.width - shape.width * scale) / 2
            let offsetY = (geometry.size.height - shape.height * scale) / 2
            let place = { (point: (x: Double, y: Double)) in
                CGPoint(x: offsetX + point.x * scale, y: offsetY + point.y * scale)
            }
            ZStack(alignment: .topLeading) {
                Path { path in
                    guard let first = shape.points.first else { return }
                    path.move(to: place(first))
                    for point in shape.points.dropFirst() { path.addLine(to: place(point)) }
                }
                .stroke(.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                if let last = shape.points.last {
                    Dot(color: .red, size: 16, ring: true).position(place(last))
                }
                if let first = shape.points.first {
                    Dot(color: .green, size: 9).position(place(first))
                }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: 260)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement()
        .accessibilityLabel("Shape of the route, north up")
    }
}

/// A start's filled dot, or a finish's ring, which leaves room inside it for a loop's start.
private struct Dot: View {
    let color: Color
    var size: CGFloat = 8
    var ring = false

    var body: some View {
        Group {
            if ring {
                Circle()
                    .strokeBorder(color, lineWidth: max(2, size / 6))
                    .background(Circle().strokeBorder(.white, lineWidth: max(3, size / 4)).padding(-1))
            } else {
                Circle()
                    .fill(color)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
