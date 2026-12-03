import Foundation
import SwiftTreeSitter

public final class TreeSitterModel: @unchecked Sendable {
    public static let shared = TreeSitterModel()

    private let lock = NSLock()
    private var queries: [TreeSitterLanguage: Query] = [:]

    public func query(for language: TreeSitterLanguage) -> Query? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = queries[language] {
            return cached
        }
        guard let query = compileQuery(for: language) else {
            return nil
        }
        queries[language] = query
        return query
    }

    public func cachedQuery(for language: TreeSitterLanguage) -> Query? {
        lock.lock()
        defer { lock.unlock() }
        return queries[language]
    }

    public func prepareQueries() {
        for codeLanguage in CodeLanguage.allLanguages where codeLanguage.language != nil {
            _ = query(for: codeLanguage.id)
        }
    }

    private func compileQuery(for language: TreeSitterLanguage) -> Query? {
        guard let codeLanguage = CodeLanguage.allLanguages.first(where: { $0.id == language }),
              let treeSitterLanguage = codeLanguage.language,
              let url = codeLanguage.queryURL()
        else {
            return nil
        }
        return try? treeSitterLanguage.query(contentsOf: url)
    }

    private init() {}
}
