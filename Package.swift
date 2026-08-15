// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "DiskScope",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DiskScope", targets: ["DiskScope"])
    ],
    targets: [
        .executableTarget(
            name: "DiskScope",
            path: "Sources/DiskScope"
        ),
        .testTarget(
            name: "DiskScopeTests",
            dependencies: ["DiskScope"]
        )
    ],
    swiftLanguageModes: [.v5]
)
