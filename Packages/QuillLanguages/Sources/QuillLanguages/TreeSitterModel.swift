import Foundation
import SwiftTreeSitter

public final class TreeSitterModel {
    public static let shared = TreeSitterModel()

    private let lock = NSLock()
    private var queries: [TreeSitterLanguage: Query] = [:]

    public func query(for language: TreeSitterLanguage) -> Query? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = queries[language] {
            return cached
        }
        guard let codeLanguage = CodeLanguage.allLanguages.first(where: { $0.id == language }),
              let treeSitterLanguage = codeLanguage.language,
              let url = codeLanguage.queryURL(),
              let query = try? treeSitterLanguage.query(contentsOf: url)
        else {
            return nil
        }
        queries[language] = query
        return query
    }

    private init() {}
}
