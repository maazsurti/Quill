import Foundation
import LanguageServerProtocol
import Observation

@MainActor
@Observable
final class ReferencesModel {
    enum Phase: Equatable {
        case idle
        case loading
        case results
        case empty
        case failed
    }

    enum Source: String, Equatable {
        case index
        case document
        case text
    }

    struct Reference: Identifiable, Hashable, Sendable {
        let id: String
        let url: URL
        let relativePath: String
        let line: Int
        let column: Int
        let length: Int
        let prefix: String
        let symbol: String
        let suffix: String
        let isDefinition: Bool

        var source: String {
            prefix + symbol + suffix
        }
    }

    struct Group: Identifiable, Hashable, Sendable {
        let id: String
        let url: URL
        let relativePath: String
        let references: [Reference]
    }

    private(set) var phase: Phase = .idle
    private(set) var source: Source = .index
    private(set) var groups: [Group] = []
    private(set) var symbol = ""

    private struct Request {
        let documentURL: URL
        let position: Position
        let symbol: String
    }

    private let service: LanguageServerService
    private let rootURL: URL
    private var generation = 0
    private var refreshTask: Task<Void, Never>?
    private var lastRequest: Request?

    init(service: LanguageServerService, rootURL: URL) {
        self.service = service
        self.rootURL = rootURL
    }

    var searchedDocumentURL: URL? {
        lastRequest?.documentURL
    }

    var count: Int {
        groups.reduce(0) { $0 + $1.references.count }
    }

    var summary: String {
        let references = count == 1 ? "1 reference" : "\(count) references"
        let files = groups.count == 1 ? "1 file" : "\(groups.count) files"
        return "\(references) in \(files)"
    }

    var kindSymbol: String {
        let prefix = groups.flatMap(\.references).first(where: \.isDefinition)?.prefix ?? ""
        let keyword = prefix
            .trimmingCharacters(in: .whitespaces)
            .split(separator: " ")
            .last
            .map(String.init) ?? ""
        switch keyword {
        case "struct", "class", "actor":
            return "cube"
        case "enum":
            return "list.bullet.rectangle"
        case "protocol":
            return "p.square"
        case "func", "init", "subscript":
            return "function"
        case "let", "var", "case", "typealias":
            return "number"
        default:
            return "text.magnifyingglass"
        }
    }

    func refresh(texts: [URL: String]) {
        guard let request = lastRequest else { return }
        search(
            documentURL: request.documentURL,
            position: request.position,
            symbol: request.symbol,
            texts: texts
        )
    }

    func search(documentURL: URL, position: Position, symbol: String, texts: [URL: String]) {
        generation += 1
        let request = generation
        self.symbol = symbol
        lastRequest = Request(documentURL: documentURL, position: position, symbol: symbol)
        refreshTask?.cancel()
        guard !symbol.isEmpty else {
            groups = []
            phase = .empty
            return
        }
        phase = .loading
        source = .index
        groups = []
        Task {
            let indexed = await service.references(url: documentURL, position: position)
            guard request == generation else { return }
            if let indexed, !indexed.isEmpty {
                let built = await Self.groups(from: indexed, rootURL: rootURL, texts: texts)
                guard request == generation else { return }
                if !built.isEmpty {
                    groups = built
                    source = .index
                    phase = .results
                    return
                }
            }
            let highlights = await service.documentHighlights(url: documentURL, position: position)
            guard request == generation else { return }
            if let highlights, !highlights.isEmpty {
                let built = await Self.groups(from: highlights, rootURL: rootURL, texts: texts)
                guard request == generation else { return }
                if !built.isEmpty {
                    groups = built
                    source = .document
                    phase = .results
                    return
                }
            }
            let fallback = await Self.fallbackLocations(
                symbol: symbol,
                documentURL: documentURL,
                rootURL: rootURL,
                texts: texts
            )
            guard request == generation else { return }
            if !fallback.locations.isEmpty {
                let built = await Self.groups(from: fallback.locations, rootURL: rootURL, texts: texts)
                guard request == generation else { return }
                if !built.isEmpty {
                    groups = built
                    source = .text
                    phase = .results
                    return
                }
            }
            if indexed == nil, highlights == nil, !fallback.readActiveDocument {
                phase = .failed
            } else {
                phase = .empty
            }
        }
    }

    func activeDocumentDidChange(to url: URL?) {
        guard lastRequest != nil else { return }
        guard let url, isTracking(url.standardizedFileURL) else {
            clear()
            return
        }
    }

    func documentDidChange(url: URL, texts: @escaping @MainActor () -> [URL: String]) {
        guard lastRequest != nil, isTracking(url.standardizedFileURL) else { return }
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            refresh(texts: texts())
        }
    }

    func isTracking(_ url: URL) -> Bool {
        if lastRequest?.documentURL.standardizedFileURL == url { return true }
        return groups.contains { $0.url.standardizedFileURL == url }
    }

    func clear() {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        lastRequest = nil
        groups = []
        symbol = ""
        source = .index
        phase = .idle
    }

    private nonisolated static func fallbackLocations(
        symbol: String,
        documentURL: URL,
        rootURL: URL,
        texts: [URL: String]
    ) async -> (locations: [Location], readActiveDocument: Bool) {
        await Task.detached(priority: .userInitiated) {
            let activeURL = documentURL.standardizedFileURL
            let activeText = texts[activeURL] ?? (try? String(contentsOf: activeURL, encoding: .utf8))
            guard let activeText else {
                return ([], false)
            }
            var locations = scanOccurrences(of: symbol, in: activeText, uri: activeURL.absoluteString, limit: 500)
            let isScoped = isLocallyScoped(symbol: symbol, in: activeText)
            if !isScoped, locations.count < 500 {
                let targetExtension = activeURL.pathExtension.lowercased()
                let skippedDirs: Set<String> = [".build", "DerivedData", "Pods", "node_modules", ".git", ".swiftpm"]
                var visited: Set<String> = [activeURL.path]
                var scannedFiles = 1
                let maxFiles = 200
                let maxMatches = 500

                for (openURL, openText) in texts {
                    let standardized = openURL.standardizedFileURL
                    guard standardized.pathExtension.lowercased() == targetExtension,
                          visited.insert(standardized.path).inserted else { continue }
                    scannedFiles += 1
                    locations.append(contentsOf: scanOccurrences(
                        of: symbol,
                        in: openText,
                        uri: standardized.absoluteString,
                        limit: maxMatches - locations.count
                    ))
                    if scannedFiles >= maxFiles || locations.count >= maxMatches { break }
                }

                if scannedFiles < maxFiles, locations.count < maxMatches {
                    let candidates = collectFallbackFiles(
                        rootURL: rootURL,
                        targetExtension: targetExtension,
                        skippedDirs: skippedDirs,
                        visited: visited,
                        limit: maxFiles - scannedFiles
                    )
                    for standardized in candidates {
                        guard let contents = try? String(contentsOf: standardized, encoding: .utf8) else { continue }
                        scannedFiles += 1
                        if contents.contains(symbol) {
                            locations.append(contentsOf: scanOccurrences(
                                of: symbol,
                                in: contents,
                                uri: standardized.absoluteString,
                                limit: maxMatches - locations.count
                            ))
                        }
                        if scannedFiles >= maxFiles || locations.count >= maxMatches { break }
                    }
                }
            }
            return (locations, true)
        }.value
    }

    private nonisolated static func collectFallbackFiles(
        rootURL: URL,
        targetExtension: String,
        skippedDirs: Set<String>,
        visited: Set<String>,
        limit: Int
    ) -> [URL] {
        guard limit > 0,
              let enumerator = FileManager.default.enumerator(
                  at: rootURL,
                  includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
                  options: [.skipsHiddenFiles]
              ) else { return [] }
        var seen = visited
        var files: [URL] = []
        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values?.isDirectory == true {
                if skippedDirs.contains(name) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let standardized = fileURL.standardizedFileURL
            guard standardized.pathExtension.lowercased() == targetExtension,
                  seen.insert(standardized.path).inserted else { continue }
            files.append(standardized)
            if files.count >= limit { break }
        }
        return files
    }

    private nonisolated static func isLocallyScoped(symbol: String, in text: String) -> Bool {
        let keywords = ["let", "var", "func", "struct", "class", "enum", "protocol", "actor", "typealias", "init"]
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains(symbol),
                  trimmed.hasPrefix("private ") || trimmed.hasPrefix("fileprivate ") else { continue }
            for keyword in keywords {
                let pattern = "\(keyword) \(symbol)"
                if trimmed.contains(pattern) {
                    return true
                }
            }
        }
        return false
    }

    private nonisolated static func scanOccurrences(
        of symbol: String,
        in text: String,
        uri: String,
        limit: Int
    ) -> [Location] {
        guard limit > 0, !symbol.isEmpty else { return [] }
        let symbolUnits = Array(symbol.utf16)
        let symbolCount = symbolUnits.count
        let units = Array(text.utf16)
        let total = units.count
        var results: [Location] = []
        var line = 0
        var column = 0
        var index = 0
        var inBlockComment = false
        var inLineComment = false
        var inString = false

        while index < total {
            let ch = units[index]
            if ch == 0x0A {
                line += 1
                column = 0
                inLineComment = false
                index += 1
                continue
            }
            if inLineComment {
                index += 1
                column += 1
                continue
            }
            if inBlockComment {
                if ch == 0x2A, index + 1 < total, units[index + 1] == 0x2F {
                    inBlockComment = false
                    index += 2
                    column += 2
                    continue
                }
                index += 1
                column += 1
                continue
            }
            if inString {
                if ch == 0x5C, index + 1 < total {
                    if units[index + 1] == 0x0A {
                        line += 1
                        column = 0
                    } else {
                        column += 2
                    }
                    index += 2
                    continue
                }
                if ch == 0x22 {
                    inString = false
                }
                index += 1
                column += 1
                continue
            }
            if ch == 0x2F, index + 1 < total {
                let next = units[index + 1]
                if next == 0x2F {
                    inLineComment = true
                    index += 2
                    column += 2
                    continue
                }
                if next == 0x2A {
                    inBlockComment = true
                    index += 2
                    column += 2
                    continue
                }
            }
            if ch == 0x22 {
                inString = true
                index += 1
                column += 1
                continue
            }
            if ch == symbolUnits[0], index + symbolCount <= total {
                let prevIsIdent = index > 0 && isIdentifier(units[index - 1])
                let nextIsIdent = (index + symbolCount < total) && isIdentifier(units[index + symbolCount])
                if !prevIsIdent && !nextIsIdent {
                    var matched = true
                    for offset in 1..<symbolCount {
                        if units[index + offset] != symbolUnits[offset] {
                            matched = false
                            break
                        }
                    }
                    if matched {
                        let start = Position(line: line, character: column)
                        let end = Position(line: line, character: column + symbolCount)
                        results.append(Location(uri: uri, range: LSPRange(start: start, end: end)))
                        if results.count >= limit {
                            return results
                        }
                        index += symbolCount
                        column += symbolCount
                        continue
                    }
                }
            }
            index += 1
            column += 1
        }
        return results
    }

    private nonisolated static func groups(
        from locations: [Location],
        rootURL: URL,
        texts: [URL: String]
    ) async -> [Group] {
        await Task.detached(priority: .userInitiated) {
            var order: [String] = []
            var buckets: [String: [Location]] = [:]
            for location in locations {
                guard let url = URL(string: location.uri), url.isFileURL else { continue }
                let path = url.standardizedFileURL.path
                if buckets[path] == nil {
                    buckets[path] = []
                    order.append(path)
                }
                buckets[path]?.append(location)
            }

            var groups: [Group] = []
            for path in order {
                let url = URL(fileURLWithPath: path)
                let relativePath = FileTree.relativePath(from: rootURL, to: url)
                let contents = texts[url.standardizedFileURL]
                    ?? (try? String(contentsOf: url, encoding: .utf8))
                let lines = contents?.components(separatedBy: "\n") ?? []
                var seen: Set<String> = []
                var references: [Reference] = []
                for location in (buckets[path] ?? []).sorted(by: {
                    ($0.range.start.line, $0.range.start.character) < ($1.range.start.line, $1.range.start.character)
                }) {
                    let lineIndex = location.range.start.line
                    let line = lineIndex + 1
                    let id = "\(relativePath):\(line):\(location.range.start.character)"
                    guard seen.insert(id).inserted else { continue }
                    let raw = lines.indices.contains(lineIndex) ? lines[lineIndex] : ""
                    let parts = textParts(raw: raw, range: location.range)
                    references.append(Reference(
                        id: id,
                        url: url,
                        relativePath: relativePath,
                        line: line,
                        column: parts.column + 1,
                        length: parts.length,
                        prefix: parts.prefix,
                        symbol: parts.symbol,
                        suffix: parts.suffix,
                        isDefinition: isDefinition(prefix: parts.prefix)
                    ))
                }
                guard !references.isEmpty else { continue }
                groups.append(Group(
                    id: relativePath,
                    url: url,
                    relativePath: relativePath,
                    references: references
                ))
            }
            return groups.sorted {
                $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
            }
        }.value
    }

    private nonisolated static func isDefinition(prefix: String) -> Bool {
        let trimmed = prefix.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        let keywords: Set<String> = [
            "let", "var", "func", "struct", "class", "enum", "protocol", "actor",
            "typealias", "case", "init", "subscript"
        ]
        let word = trimmed
            .split(separator: " ")
            .last
            .map(String.init)?
            .trimmingCharacters(in: CharacterSet(charactersIn: ":({,<"))
        return word.map(keywords.contains) ?? false
    }

    private nonisolated static func isIdentifier(_ value: UInt16) -> Bool {
        (value >= 97 && value <= 122)
            || (value >= 65 && value <= 90)
            || (value >= 48 && value <= 57)
            || value == 95
    }

    private nonisolated static func textParts(
        raw: String,
        range: LSPRange
    ) -> (prefix: String, symbol: String, suffix: String, column: Int, length: Int) {
        let line = raw as NSString
        var trim = 0
        while trim < line.length, line.character(at: trim) == 0x20 || line.character(at: trim) == 0x09 {
            trim += 1
        }
        var start = min(max(0, range.start.character), line.length)
        var end = range.end.line == range.start.line
            ? min(max(start, range.end.character), line.length)
            : line.length
        if end - start <= 1 {
            var low = start
            var high = start
            while high < line.length, isIdentifier(line.character(at: high)) {
                high += 1
            }
            while low > 0, isIdentifier(line.character(at: low - 1)) {
                low -= 1
            }
            start = low
            end = max(start + 1, high)
        }
        end = min(max(end, start), line.length)
        let length = max(1, end - start)
        let prefixStart = min(trim, start)
        return (
            line.substring(with: NSRange(location: prefixStart, length: start - prefixStart)),
            line.substring(with: NSRange(location: start, length: end - start)),
            line.substring(from: end),
            start,
            length
        )
    }
}
