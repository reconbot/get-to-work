// swift-tools-version: 6.0
import PackageDescription

// Foundation only, so its tests run on Linux as well as in Xcode.
let package = Package(
    name: "CommuteCore",
    platforms: [.iOS(.v18), .watchOS(.v11), .macOS(.v15)],
    products: [.library(name: "CommuteCore", targets: ["CommuteCore"])],
    targets: [
        .target(name: "CommuteCore"),
        // Run by scripts/schedule.sh.
        .executableTarget(name: "pack-schedule", dependencies: ["CommuteCore"]),
        .testTarget(name: "CommuteCoreTests", dependencies: ["CommuteCore"], resources: [.copy("Fixtures")]),
    ]
)
