// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "QuillLanguages",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "QuillLanguages", targets: ["QuillLanguages"])
    ],
    dependencies: [
        .package(url: "https://github.com/ChimeHQ/SwiftTreeSitter.git", revision: "08ef81eb8620617b55b08868126707ad72bf754f"),
        .package(url: "https://github.com/alex-pinkus/tree-sitter-swift.git", exact: "0.7.4-with-generated-files"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-json.git", exact: "0.24.8"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-xml.git", exact: "0.7.0"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-yaml.git", exact: "0.7.0"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-markdown.git", exact: "0.5.1"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-bash.git", exact: "0.23.3"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-javascript.git", exact: "0.23.1"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-ruby.git", exact: "0.23.1"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-objc.git", exact: "3.0.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-python.git", exact: "0.23.6"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-toml.git", exact: "0.7.0"),
        .package(url: "https://github.com/justinmk/tree-sitter-ini.git", exact: "1.4.0"),
        .package(url: "https://github.com/make-language-server/tree-sitter-make.git", revision: "f3a05ef9b2c89774bd89a50c2430ad2fca997012")
    ],
    targets: [
        .target(
            name: "QuillLanguages",
            dependencies: [
                .product(name: "SwiftTreeSitter", package: "SwiftTreeSitter"),
                .product(name: "TreeSitterSwift", package: "tree-sitter-swift"),
                .product(name: "TreeSitterJSON", package: "tree-sitter-json"),
                .product(name: "TreeSitterXML", package: "tree-sitter-xml"),
                .product(name: "TreeSitterYAML", package: "tree-sitter-yaml"),
                .product(name: "TreeSitterMarkdown", package: "tree-sitter-markdown"),
                .product(name: "TreeSitterBash", package: "tree-sitter-bash"),
                .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
                .product(name: "TreeSitterRuby", package: "tree-sitter-ruby"),
                .product(name: "TreeSitterObjc", package: "tree-sitter-objc"),
                .product(name: "TreeSitterPython", package: "tree-sitter-python"),
                .product(name: "TreeSitterTOML", package: "tree-sitter-toml"),
                .product(name: "TreeSitterIni", package: "tree-sitter-ini"),
                .product(name: "TreeSitterMake", package: "tree-sitter-make")
            ],
            resources: [.copy("Resources")]
        )
    ]
)
