import Foundation

public struct ServerSpec: Sendable, Identifiable, Hashable {
    public let id: String
    public let languageIDs: Set<String>
    public let fileExtensions: Set<String>
    public let executableCandidates: [String]
    public let arguments: [String]
    public let isSourceKit: Bool

    public init(
        id: String,
        languageIDs: Set<String>,
        fileExtensions: Set<String>,
        executableCandidates: [String],
        arguments: [String] = [],
        isSourceKit: Bool = false
    ) {
        self.id = id
        self.languageIDs = languageIDs
        self.fileExtensions = fileExtensions
        self.executableCandidates = executableCandidates
        self.arguments = arguments
        self.isSourceKit = isSourceKit
    }

    public static let sourceKit = ServerSpec(
        id: "sourcekit-lsp",
        languageIDs: ["swift", "c", "cpp", "objective-c", "objective-cpp", "metal"],
        fileExtensions: ["swift", "swiftinterface", "swiftmodule", "h", "m", "mm", "c", "cc", "cpp", "cxx", "hpp", "metal"],
        executableCandidates: ["/usr/bin/xcrun"],
        arguments: ["--find", "sourcekit-lsp"],
        isSourceKit: true
    )

    public static let registry: [ServerSpec] = [
        .sourceKit,
        ServerSpec(
            id: "typescript",
            languageIDs: ["typescript", "typescriptreact", "javascript", "javascriptreact"],
            fileExtensions: ["ts", "tsx", "js", "jsx", "mjs", "cjs"],
            executableCandidates: ["typescript-language-server"],
            arguments: ["--stdio"]
        ),
        ServerSpec(
            id: "pyright",
            languageIDs: ["python"],
            fileExtensions: ["py", "pyi"],
            executableCandidates: ["pyright-langserver"],
            arguments: ["--stdio"]
        ),
        ServerSpec(
            id: "pylsp",
            languageIDs: ["python"],
            fileExtensions: ["py", "pyi"],
            executableCandidates: ["pylsp"],
            arguments: []
        ),
        ServerSpec(
            id: "yaml",
            languageIDs: ["yaml"],
            fileExtensions: ["yaml", "yml"],
            executableCandidates: ["yaml-language-server"],
            arguments: ["--stdio"]
        ),
        ServerSpec(
            id: "json",
            languageIDs: ["json", "jsonc"],
            fileExtensions: ["json", "jsonc"],
            executableCandidates: ["vscode-json-language-server"],
            arguments: ["--stdio"]
        )
    ]

    public static func languageID(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "swift", "swiftinterface", "swiftmodule": "swift"
        case "h": "objective-c"
        case "m": "objective-c"
        case "mm": "objective-cpp"
        case "c": "c"
        case "cc", "cpp", "cxx": "cpp"
        case "hpp": "cpp"
        case "metal": "metal"
        case "ts": "typescript"
        case "tsx": "typescriptreact"
        case "js", "mjs", "cjs": "javascript"
        case "jsx": "javascriptreact"
        case "py", "pyi": "python"
        case "yaml", "yml": "yaml"
        case "json", "jsonc": "json"
        default: url.pathExtension.lowercased()
        }
    }

    public static func lookup(for url: URL, pathLookup: (String) -> String?) -> ServerSpec? {
        let languageID = languageID(for: url)
        return registry.first { spec in
            guard spec.languageIDs.contains(languageID) else { return false }
            return spec.executableCandidates.contains { pathLookup($0) != nil }
        }
    }
}
