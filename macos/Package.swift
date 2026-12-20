// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AntiDive",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AntiDive", targets: ["AntiDive"])
    ],
    targets: [
        .executableTarget(
            name: "AntiDive",
            path: "Sources"
        )
    ]
)
