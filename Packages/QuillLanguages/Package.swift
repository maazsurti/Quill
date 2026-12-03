// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "QuillLanguages",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "QuillLanguages", targets: ["QuillLanguages"])
    ],
    dependencies: [
        .package(url: "https://github.com/ChimeHQ/SwiftTreeSitter.git", exact: "0.25.0"),
        .package(url: "https://github.com/alex-pinkus/tree-sitter-swift.git", exact: "0.7.4-with-generated-files"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-json.git", exact: "0.24.8")
    ],
    targets: [
        .target(
            name: "QuillLanguages",
            dependencies: [
                .product(name: "SwiftTreeSitter", package: "SwiftTreeSitter"),
                .product(name: "TreeSitterSwift", package: "tree-sitter-swift"),
                .product(name: "TreeSitterJSON", package: "tree-sitter-json")
            ],
            resources: [.copy("Resources")]
        )
    ]
)
