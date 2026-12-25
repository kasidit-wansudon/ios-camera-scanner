// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CameraScanner",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "CameraScanner", targets: ["CameraScanner"]),
    ],
    targets: [
        .target(name: "CameraScanner"),
        .executableTarget(name: "scan-file", dependencies: ["CameraScanner"], path: "Examples/ScanFile"),
        .testTarget(name: "CameraScannerTests", dependencies: ["CameraScanner"]),
    ]
)
