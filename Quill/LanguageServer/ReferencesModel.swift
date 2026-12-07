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
        groups = []
        Task {
            guard let locations = await service.references(url: documentURL, position: position) else {
                guard request == generation else { return }
                phase = .failed
                return
            }
            guard request == generation else { return }
            let built = await Self.groups(from: locations, rootURL: rootURL, texts: texts)
            guard request == generation else { return }
            groups = built
            phase = built.isEmpty ? .empty : .results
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
        phase = .idle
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
