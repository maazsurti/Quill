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

    private let service: LanguageServerService
    private let rootURL: URL
    private var generation = 0

    init(service: LanguageServerService, rootURL: URL) {
        self.service = service
        self.rootURL = rootURL
    }

    var count: Int {
        groups.reduce(0) { $0 + $1.references.count }
    }

    func search(documentURL: URL, position: Position, symbol: String, texts: [URL: String]) {
        generation += 1
        let request = generation
        self.symbol = symbol
        guard !symbol.isEmpty else {
            groups = []
            phase = .empty
            return
        }
        phase = .loading
        groups = []
        Task {
            let locations = await service.references(url: documentURL, position: position)
            guard request == generation else { return }
            let built = await Self.groups(from: locations, rootURL: rootURL, texts: texts)
            guard request == generation else { return }
            groups = built
            phase = built.isEmpty ? .empty : .results
        }
    }

    func clear() {
        generation += 1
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
                        column: location.range.start.character + 1,
                        length: parts.length,
                        prefix: parts.prefix,
                        symbol: parts.symbol,
                        suffix: parts.suffix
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

    private nonisolated static func isIdentifier(_ value: UInt16) -> Bool {
        (value >= 97 && value <= 122)
            || (value >= 65 && value <= 90)
            || (value >= 48 && value <= 57)
            || value == 95
    }

    private nonisolated static func textParts(
        raw: String,
        range: LSPRange
    ) -> (prefix: String, symbol: String, suffix: String, length: Int) {
        let line = raw as NSString
        var trim = 0
        while trim < line.length, line.character(at: trim) == 0x20 || line.character(at: trim) == 0x09 {
            trim += 1
        }
        let start = min(max(0, range.start.character), line.length)
        var end = range.end.line == range.start.line
            ? min(max(start, range.end.character), line.length)
            : line.length
        if end <= start {
            var scan = start
            while scan < line.length, isIdentifier(line.character(at: scan)) {
                scan += 1
            }
            end = max(start + 1, scan)
        }
        let trimmedStart = min(max(0, start - trim), line.length)
        let trimmedEnd = min(max(trimmedStart, end - trim), line.length)
        let length = max(1, end - start)
        guard trimmedStart < trimmedEnd else {
            return ("", line.substring(from: trim), "", length)
        }
        return (
            line.substring(with: NSRange(location: trim, length: trimmedStart - trim)),
            line.substring(with: NSRange(location: trimmedStart, length: trimmedEnd - trimmedStart)),
            line.substring(from: trimmedEnd),
            length
        )
    }
}
