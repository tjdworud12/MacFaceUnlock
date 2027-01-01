// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacFaceUnlock",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacFaceUnlock", targets: ["MacFaceUnlock"])
    ],
    targets: [
        .executableTarget(
            name: "MacFaceUnlock",
            path: "Sources/MacFaceUnlock",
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
