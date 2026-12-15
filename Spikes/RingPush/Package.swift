// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RingPushSpike",
    platforms: [
        .iOS(.v15),
        .macOS(.v13)
    ],
    products: [
        .library(name: "RingPushSpike", targets: ["RingPushSpike"]),
        .executable(name: "ring-push-probe", targets: ["ring-push-probe"])
    ],
    targets: [
        .target(name: "RingPushSpike"),
        .executableTarget(
            name: "ring-push-probe",
            dependencies: ["RingPushSpike"]
        ),
        .testTarget(
            name: "RingPushSpikeTests",
            dependencies: ["RingPushSpike"]
        )
    ]
)
