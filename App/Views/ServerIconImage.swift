import SwiftUI

/// One of the server's icons (`ServerIcon`), at a fixed size that grows with the text size.
/// The icons are resizable vector images, so without a frame one fills whatever room it's given:
/// in a `Label` on a page, half the screen.
struct ServerIconImage: View {
    let name: String
    @ScaledMetric private var size: Double

    init(_ name: String, size: Double = 22, relativeTo style: Font.TextStyle = .body) {
        self.name = name
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    var body: some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }
}
