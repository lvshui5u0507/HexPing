// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentPingWheel",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AgentPingWheel", targets: ["AgentPingWheel"])
    ],
    targets: [
        .executableTarget(
            name: "AgentPingWheel",
            path: "Sources/AgentPingWheel",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit")
            ]
        )
    ]
)
