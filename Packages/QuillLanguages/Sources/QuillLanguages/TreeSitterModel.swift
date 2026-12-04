import Foundation
import SwiftTreeSitter

public final class TreeSitterModel: @unchecked Sendable {
    public static let shared = TreeSitterModel()

    private let lock = NSLock()
    private var languages: [TreeSitterLanguage: Language] = [:]
    private var queries: [TreeSitterLanguage: Query] = [:]

    public func language(for language: TreeSitterLanguage) -> Language? {
        lock.lock()
        if let cached = languages[language] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let codeLanguage = CodeLanguage.allLanguages.first(where: { $0.id == language }),
              let created = codeLanguage.language
        else {
            return nil
        }

        lock.lock()
        let result = languages[language] ?? created
        languages[language] = result
        lock.unlock()
        return result
    }

    public func query(for language: TreeSitterLanguage) -> Query? {
        lock.lock()
        if let cached = queries[language] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let codeLanguage = CodeLanguage.allLanguages.first(where: { $0.id == language }),
              let treeSitterLanguage = self.language(for: language),
              let url = codeLanguage.queryURL(),
              let query = try? treeSitterLanguage.query(contentsOf: url)
        else {
            return nil
        }

        lock.lock()
        let result = queries[language] ?? query
        queries[language] = result
        lock.unlock()
        return result
    }

    public func cachedQuery(for language: TreeSitterLanguage) -> Query? {
        lock.lock()
        defer { lock.unlock() }
        return queries[language]
    }

    public func warm(_ languages: [TreeSitterLanguage]) {
        for language in languages {
            _ = self.language(for: language)
            _ = query(for: language)
        }
    }

    public func prepareQueries() {
        warm(CodeLanguage.allLanguages.compactMap { $0.queryResource == nil ? nil : $0.id })
    }

    private init() {}
}
