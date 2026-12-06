// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MacTemizlik",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacTemizlik", targets: ["MacTemizlik"]),
    ],
    targets: [
        .target(name: "TemizlikCore"),
        .executableTarget(name: "MacTemizlik", dependencies: ["TemizlikCore"]),
        .testTarget(name: "TemizlikCoreTests", dependencies: ["TemizlikCore"]),
    ]
)
