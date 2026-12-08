// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TrimShot",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "TrimShot",
            path: "Sources/TrimShot",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
            ]
        ),
        .testTarget(
            name: "TrimShotTests",
            dependencies: ["TrimShot"],
            path: "Tests/TrimShotTests"
        ),
    ]
)
