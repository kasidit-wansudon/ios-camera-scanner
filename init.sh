#!/bin/bash
# init.sh — Scaffold Swift iOS Camera Scanner project
set -e
echo "Scaffolding ios-camera-scanner..."
mkdir -p Sources/CameraScanner/Camera
mkdir -p Sources/CameraScanner/Scanner
mkdir -p Sources/CameraScanner/Recognition
mkdir -p Sources/CameraScanner/UI
mkdir -p Tests/CameraScannerTests

cat > Package.swift << 'EOF'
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
EOF

cat > .gitignore << 'EOF'
.DS_Store
.build/
DerivedData/
.swiftpm/
EOF

echo "✅ ios-camera-scanner scaffold complete!"
