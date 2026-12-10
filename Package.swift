// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HOMEos",
    platforms: [
        .iOS(.v15),
        .macOS(.v13)
    ],
    products: [
        .library(name: "HomeCore", targets: ["HomeCore"]),
        .executable(name: "homecore-cli", targets: ["homecore-cli"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
        .package(url: "https://github.com/attaswift/BigInt.git", exact: "6.0.1")
    ],
    targets: [
        .target(
            name: "HomeCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "BigInt", package: "BigInt")
            ],
            resources: []
        ),
        .executableTarget(
            name: "homecore-cli",
            dependencies: ["HomeCore"]
        ),
        .testTarget(
            name: "HomeCoreTests",
            dependencies: ["HomeCore"],
            resources: [.copy("Fixtures")]
        )
    ]
)
