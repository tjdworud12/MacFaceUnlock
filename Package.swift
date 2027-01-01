// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NeoGlance",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "NeoGlance", targets: ["NeoGlance"])
    ],
    targets: [
        .executableTarget(
            name: "NeoGlance",
            path: "Sources/NeoGlance",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AppKit"),
                .linkedFramework("Security"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
