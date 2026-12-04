import Foundation
import QuillLanguages

enum HighlightWarmup {
    private static let fileLimit = 3000
    private static let skippedDirectories: Set<String> = ["node_modules", "Pods", "DerivedData", "Carthage", "build"]

    static func start(projectURL: URL? = nil) {
        Task.detached(priority: .utility) {
            var languages: [TreeSitterLanguage] = [.swift]
            if let projectURL {
                languages.append(contentsOf: self.languages(in: projectURL))
            }
            TreeSitterModel.shared.warm(languages)
        }
    }

    private static func languages(in root: URL) -> [TreeSitterLanguage] {
        guard let enumerator = FileManager.default.enumerator(
            at: root.standardizedFileURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var found: Set<TreeSitterLanguage> = []
        var visited = 0
        for case let url as URL in enumerator {
            visited += 1
            if visited > fileLimit { break }
            let name = url.lastPathComponent
            if skippedDirectories.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            let ext = url.pathExtension.lowercased()
            let language = CodeLanguage.allLanguages.first { codeLanguage in
                (!ext.isEmpty && codeLanguage.extensions.contains(ext))
                    || codeLanguage.fileNames.contains(where: { $0 == name || $0.lowercased() == name.lowercased() })
            }
            if let id = language?.id, id != .plainText, id != .swift, id != .markdownInline {
                found.insert(id)
            }
        }
        return TreeSitterLanguage.allCases.filter { found.contains($0) }
    }
}
