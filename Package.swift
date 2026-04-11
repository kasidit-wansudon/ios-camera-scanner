// swift-tools-version: 5.10
import PackageDescription

// Swift Package for ios-camera-scanner
let package = Package(
    name: "CameraScanner",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "CameraScanner", targets: ["CameraScanner"]),
    ],
    targets: [
        .target(name: "CameraScanner",
                path: "Sources/CameraScanner",
                linkerSettings: [.linkedFramework("AVFoundation"), .linkedFramework("Vision"), .linkedFramework("VisionKit")]),
        .testTarget(name: "CameraScannerTests",
                    dependencies: ["CameraScanner"],
                    path: "Tests/CameraScannerTests"),
    ]
)
