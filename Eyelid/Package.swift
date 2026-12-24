// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Eyelid",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Eyelid",
            path: "Sources/Eyelid"
        ),
        .testTarget(
            name: "EyelidTests",
            dependencies: ["Eyelid"]
        ),
    ]
)
