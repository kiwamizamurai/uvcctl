// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "uvcctl",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "uvcctl", targets: ["uvcctl"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.6.0")
    ],
    targets: [
        .executableTarget(
            name: "uvcctl",
            dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]
        ),
        .testTarget(name: "uvcctlTests", dependencies: ["uvcctl"])
    ]
)
