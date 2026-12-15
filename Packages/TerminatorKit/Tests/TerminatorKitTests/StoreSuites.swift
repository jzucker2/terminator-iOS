import Testing

/// Every suite that makes SwiftData stores, nested here so they run one at a time: Core Data can
/// crash when stores are set up in parallel, and `.serialized` on a suite only keeps its own tests
/// apart, not two suites. A new such suite goes in an `extension StoreSuites`.
@Suite(.serialized)
enum StoreSuites {}
