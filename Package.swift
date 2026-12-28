// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DITAutoImport",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "DITCore", targets: ["DITCore"]),
        .library(name: "DITFixtures", targets: ["DITFixtures"]),
        .executable(name: "DITAutoImport", targets: ["DITAutoImport"]),
        .executable(name: "DITSelfTest", targets: ["DITSelfTest"]),
        .executable(name: "dit-fixtures", targets: ["DITFixturesCLI"])
    ],
    targets: [
        .target(
            name: "DITCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("Metal"),
                .linkedFramework("Accelerate"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("CryptoKit")
            ]
        ),
        .target(
            name: "DITFixtures",
            dependencies: ["DITCore"],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "DITFixturesCLI",
            dependencies: ["DITFixtures"]
        ),
        .executableTarget(
            name: "DITAutoImport",
            dependencies: ["DITCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudioKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreText"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "DITSelfTest",
            dependencies: ["DITCore", "DITFixtures"]
        )
    ]
)
