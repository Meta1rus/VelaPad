// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VelaPad",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "VelaPad", targets: ["VelaPad"])],
    targets: [
        .target(name: "PadCore"),
        .target(name: "TrackpadBridge", linkerSettings: [.linkedFramework("CoreFoundation")]),
        .executableTarget(name: "VelaPad", dependencies: ["PadCore", "TrackpadBridge"]),
        .testTarget(name: "PadCoreTests", dependencies: ["PadCore"])
    ],
    swiftLanguageModes: [.v5]
)
