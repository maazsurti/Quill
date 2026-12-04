// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuillLanguageServer",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "QuillLanguageServer", targets: ["QuillLanguageServer"])
    ],
    dependencies: [
        .package(url: "https://github.com/ChimeHQ/LanguageServerProtocol", exact: "0.14.2")
    ],
    targets: [
        .target(
            name: "QuillLanguageServer",
            dependencies: [
                .product(name: "LanguageServerProtocol", package: "LanguageServerProtocol")
            ]
        ),
        .testTarget(
            name: "QuillLanguageServerTests",
            dependencies: ["QuillLanguageServer"]
        )
    ]
)
