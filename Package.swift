// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Slate",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Slate", targets: ["Slate"]),
        .executable(name: "SlateTests", targets: ["SlateTests"])
    ],
    targets: [
        .target(
            name: "SlateCore",
            path: "Sources/SlateCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("ImageIO"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("VideoToolbox")
            ]
        ),
        .executableTarget(
            name: "Slate",
            dependencies: ["SlateCore"],
            path: "Sources/Slate",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "SlateTests",
            dependencies: ["SlateCore"],
            path: "Tests/SlateTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
