// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RingWebRTCSpike",
    platforms: [
        .iOS(.v15),
        .macOS(.v13)
    ],
    products: [
        .library(name: "RingWebRTCSpike", targets: ["RingWebRTCSpike"]),
        .executable(name: "ring-webrtc-offer-probe", targets: ["ring-webrtc-offer-probe"])
    ],
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC.git", exact: "159.0.0")
    ],
    targets: [
        .target(
            name: "RingWebRTCSpike",
            dependencies: [
                .product(name: "WebRTC", package: "WebRTC", condition: .when(platforms: [.iOS, .macOS]))
            ]
        ),
        .executableTarget(
            name: "ring-webrtc-offer-probe",
            dependencies: [
                "RingWebRTCSpike",
                .product(name: "WebRTC", package: "WebRTC", condition: .when(platforms: [.iOS, .macOS]))
            ]
        ),
        .testTarget(
            name: "RingWebRTCSpikeTests",
            dependencies: ["RingWebRTCSpike"]
        )
    ]
)
