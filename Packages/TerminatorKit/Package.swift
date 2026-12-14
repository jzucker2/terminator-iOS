// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TerminatorKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "TerminatorKit", targets: ["TerminatorKit"])
    ],
    targets: [
        .target(name: "TerminatorKit"),
        .testTarget(name: "TerminatorKitTests", dependencies: ["TerminatorKit"])
    ]
)
