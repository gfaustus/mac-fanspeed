// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "FanSpeed",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "FanSpeed", targets: ["FanSpeed"])
    ],
    targets: [
        .executableTarget(
            name: "FanSpeed",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "FanSpeedTests",
            dependencies: ["FanSpeed"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
