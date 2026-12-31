// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "DocCompressor",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "DocCompressor",
            path: "Sources/DocCompressor"
        ),
        .testTarget(
            name: "DocCompressorTests",
            dependencies: ["DocCompressor"],
            path: "Tests/DocCompressorTests"
        )
    ]
)
