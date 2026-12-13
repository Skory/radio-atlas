// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "RadioAtlas",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "RadioAtlasCore",
            targets: ["RadioAtlasCore"]
        ),
        .executable(
            name: "RadioAtlas",
            targets: ["RadioAtlasApp"]
        )
    ],
    targets: [
        .target(
            name: "RadioAtlasCore",
            path: "Sources/RadioAtlasCore",
            resources: [
                .copy("Resources/countries.json"),
                .copy("Resources/country-search.json"),
                .copy("Resources/NOTICE.md"),
                .copy("Resources/LICENSE")
            ],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "RadioAtlasApp",
            dependencies: ["RadioAtlasCore"],
            path: "Sources/RadioAtlasApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("SceneKit"),
                .linkedFramework("AVKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "RadioAtlasCoreTests",
            dependencies: ["RadioAtlasCore"],
            path: "Tests/RadioAtlasCoreTests"
        )
    ]
)
