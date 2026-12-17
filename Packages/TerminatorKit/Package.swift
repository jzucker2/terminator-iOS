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
        // name_cases.json is the server's own, copied as it is (ServerNameTidyingTests).
        .testTarget(name: "TerminatorKitTests", dependencies: ["TerminatorKit"], resources: [.copy("Resources/name_cases.json")])
    ]
)
