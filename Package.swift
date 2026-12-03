// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SoundScope",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SoundScopeDSP", targets: ["SoundScopeDSP"]),
        .executable(name: "SoundScope", targets: ["SoundScope"]),
        .executable(name: "SoundScopeVerify", targets: ["SoundScopeVerify"])
    ],
    targets: [
        .target(
            name: "SoundScopeIPC",
            path: "Sources/SoundScopeIPC",
            publicHeadersPath: "include"
        ),
        .target(
            name: "SoundScopeDSP",
            path: "Sources/SoundScopeDSP",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "SoundScope",
            dependencies: ["SoundScopeDSP", "SoundScopeIPC"],
            path: "Sources/SoundScope",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .executableTarget(
            name: "SoundScopeVerify",
            dependencies: ["SoundScopeDSP", "SoundScopeIPC"],
            path: "Sources/SoundScopeVerify"
        )
    ]
)
