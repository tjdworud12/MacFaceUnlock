// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacFaceUnlock",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MacFaceUnlockCore", targets: ["MacFaceUnlockCore"]),
        .executable(name: "MacFaceUnlock", targets: ["MacFaceUnlock"])
    ],
    targets: [
        .target(
            name: "MacFaceUnlockCore",
            path: "Sources/MacFaceUnlockCore",
            linkerSettings: [
                .linkedFramework("CryptoKit")
            ]
        ),
        .executableTarget(
            name: "MacFaceUnlock",
            dependencies: ["MacFaceUnlockCore"],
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
        ),
        .testTarget(
            name: "MacFaceUnlockTests",
            dependencies: ["MacFaceUnlockCore"],
            path: "Tests/MacFaceUnlockTests"
        )
    ]
)
