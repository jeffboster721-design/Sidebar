// swift-tools-version:5.9
import PackageDescription

// The app target compiles these sources directly. This package exists so the
// council logic can be tested without a simulator: `cd Core && swift test`.
let package = Package(
    name: "CouncilCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CouncilCore", targets: ["CouncilCore"])],
    targets: [
        .target(name: "CouncilCore"),
        .testTarget(name: "CouncilCoreTests", dependencies: ["CouncilCore"]),
    ]
)
