// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AXProMax",
    platforms: [
        .iOS(.v16),
        .macOS(.v12)
    ],
    products: [
        .library(name: "AXKit", targets: ["AXCore", "AXTransport", "AXHUD", "AXMenu"]),
        .library(name: "AXApp", targets: ["AXApp"])
    ],
    targets: [
        .target(name: "AXCore"),
        .target(name: "AXTransport", dependencies: ["AXCore"]),
        .target(name: "AXHUD", dependencies: ["AXCore"]),
        .target(name: "AXMenu", dependencies: ["AXCore", "AXHUD"]),
        .target(name: "AXApp", dependencies: ["AXCore", "AXTransport", "AXHUD", "AXMenu"]),
        .testTarget(
            name: "AXKitTests",
            dependencies: ["AXCore", "AXTransport", "AXHUD", "AXMenu"],
            resources: [.copy("Fixtures")]
        )
    ]
)
