// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VoltScope",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ChargerCore", targets: ["ChargerCore"]),
        .executable(name: "VoltScope", targets: ["VoltScope"]),
        .executable(name: "voltscope-smc", targets: ["voltscope-smc"]),
        .executable(name: "voltscope-cli", targets: ["voltscope-cli"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
    ],
    targets: [
        .target(
            name: "ChargerCore",
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "voltscope-smc",
            dependencies: ["ChargerCore"]
        ),
        .executableTarget(
            name: "voltscope-cli",
            dependencies: ["ChargerCore"]
        ),
        .executableTarget(
            name: "VoltScope",
            dependencies: [
                "ChargerCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "ChargerCoreTests",
            dependencies: ["ChargerCore"]
        )
    ]
)
