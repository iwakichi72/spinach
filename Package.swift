// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "spinach",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "spinach",
            path: "Sources/spinach"
        ),
        .testTarget(
            name: "spinachTests",
            dependencies: ["spinach"],
            path: "Tests/spinachTests"
        )
    ]
)
