// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Eyelid",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.1")
    ],
    targets: [
        .executableTarget(
            name: "Eyelid",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Eyelid",
            // Where build.sh puts Sparkle.framework.
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "EyelidTests",
            dependencies: ["Eyelid"]
        ),
    ]
)
