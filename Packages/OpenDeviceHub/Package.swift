// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenDeviceHub",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OpenDeviceHubEngine", targets: ["OpenDeviceHubEngine"]),
    ],
    targets: [
        .target(name: "OpenDeviceHubPrivate"),
        .target(
            name: "OpenDeviceHubEngine",
            dependencies: ["OpenDeviceHubPrivate"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
