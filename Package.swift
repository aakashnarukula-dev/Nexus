// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Nexus",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Nexus", targets: ["Nexus"]),
    ],
    dependencies: [
        .package(path: "Vendor/SwiftTerm"),
    ],
    targets: [
        .target(name: "NexusCore"),
        .executableTarget(
            name: "Nexus",
            dependencies: ["NexusCore", .product(name: "SwiftTerm", package: "SwiftTerm")]
        ),
        .testTarget(
            name: "NexusCoreTests",
            dependencies: ["NexusCore", .product(name: "SwiftTerm", package: "SwiftTerm")]
        ),
    ]
)
