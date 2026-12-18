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
        // The server's own cases, copied as they are: name_cases.json (ServerNameTidyingTests) and
        // measurement_change_cases.json (ServerMeasurementChangeTests).
        .testTarget(
            name: "TerminatorKitTests", dependencies: ["TerminatorKit"],
            resources: [.copy("Resources/name_cases.json"), .copy("Resources/measurement_change_cases.json")]
        )
    ]
)
