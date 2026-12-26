// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HeadPlayCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "HeadPlayCore", targets: ["HeadPlayCore"]),
        .library(name: "HeadPlaySimulation", targets: ["HeadPlaySimulation"]),
    ],
    targets: [
        // Everything that can be reasoned about without a device: no UIKit, CoreMotion or Spotify SDK.
        .target(name: "HeadPlayCore"),
        // Synthetic head motion for tests and debug builds. Never a stand-in for real sensor data.
        .target(name: "HeadPlaySimulation", dependencies: ["HeadPlayCore"]),
        .testTarget(name: "HeadPlayCoreTests", dependencies: ["HeadPlayCore", "HeadPlaySimulation"]),
    ]
)
