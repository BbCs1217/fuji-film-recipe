// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "xt6-recipe",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "FujiPTP"),
        .executableTarget(name: "xt6", dependencies: ["FujiPTP"]),
        .executableTarget(name: "XT6App", dependencies: ["FujiPTP"]),
        .testTarget(name: "FujiPTPTests", dependencies: ["FujiPTP"]),
    ],
    swiftLanguageModes: [.v5]
)
