// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TerminatorKit",
    platforms: [.iOS("27.0"), .macOS("26.0")],
    products: [
        .library(name: "TerminatorKit", targets: ["TerminatorKit"])
    ],
    targets: [
        .target(name: "TerminatorKit"),
        .testTarget(name: "TerminatorKitTests", dependencies: ["TerminatorKit"])
    ]
)
