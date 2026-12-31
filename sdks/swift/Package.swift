// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BroadcastSDK",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "BroadcastSDK", targets: ["BroadcastSDK"])],
    targets: [
        .target(name: "BroadcastSDK"),
        .testTarget(name: "BroadcastSDKTests", dependencies: ["BroadcastSDK"]),
    ]
)
