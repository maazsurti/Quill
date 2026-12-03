import Foundation
import Observation

struct FinderFile: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let relativePath: String
    var id: URL { url }
}

struct FinderResult: Identifiable, Hashable, Sendable {
    let file: FinderFile
    let score: Int
    let nameIndices: [Int]
    var id: URL { file.url }
}

enum FuzzyMatcher {
    static func match(_ query: String, in text: String) -> (score: Int, indices: [Int])? {
        let needle = Array(query.lowercased())
        guard !needle.isEmpty else { return (0, []) }
        let haystack = Array(text)
        let lowered = Array(text.lowercased())
        guard needle.count <= lowered.count else { return nil }

        var indices: [Int] = []
        var score = 0
        var cursor = 0

        for character in needle {
            guard cursor < lowered.count,
                  let found = lowered[cursor...].firstIndex(of: character)
            else { return nil }

            score += 10
            if let previous = indices.last, found == previous + 1 {
                score += 15
            } else {
                score -= min(found - cursor, 20)
            }
            if found == 0 || isBoundary(haystack, at: found) {
                score += 25
            }
            indices.append(found)
            cursor = found + 1
        }

        if indices.first == 0 { score += 40 }
        score -= text.count / 4
        return (score, indices)
    }

    static let resultLimit = 200

    static func rank(
        _ files: [FinderFile],
        query: String,
        openURLs: [URL] = []
    ) -> [FinderResult] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return emptyQueryOrder(files, openURLs: openURLs) }

        var results: [FinderResult] = []
        for file in files {
            if let hit = match(trimmed, in: file.name) {
                results.append(FinderResult(file: file, score: hit.score + 1000, nameIndices: hit.indices))
            } else if let hit = match(trimmed, in: file.relativePath) {
                results.append(FinderResult(file: file, score: hit.score, nameIndices: []))
            }
        }

        let ranked = results.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.file.name.count != rhs.file.name.count {
                return lhs.file.name.count < rhs.file.name.count
            }
            let order = lhs.file.name.localizedCaseInsensitiveCompare(rhs.file.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.file.relativePath.localizedStandardCompare(rhs.file.relativePath) == .orderedAscending
        }
        return Array(ranked.prefix(resultLimit))
    }

    private static func emptyQueryOrder(_ files: [FinderFile], openURLs: [URL]) -> [FinderResult] {
        let openOrder = openURLs.map(\.standardizedFileURL)
        let byURL = Dictionary(files.map { ($0.url.standardizedFileURL, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<URL> = []
        var results: [FinderResult] = []

        for url in openOrder {
            guard let file = byURL[url], seen.insert(url).inserted else { continue }
            results.append(FinderResult(file: file, score: 0, nameIndices: []))
        }

        let remaining = files
            .filter { !seen.contains($0.url.standardizedFileURL) }
            .sorted { lhs, rhs in
                let lhsSource = ProjectFileFilter.isSourceFile(lhs)
                let rhsSource = ProjectFileFilter.isSourceFile(rhs)
                if lhsSource != rhsSource { return lhsSource }
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
            }
            .map { FinderResult(file: $0, score: 0, nameIndices: []) }

        var merged = results
        merged.append(contentsOf: remaining)
        return Array(merged.prefix(resultLimit))
    }

    private static func isBoundary(_ characters: [Character], at index: Int) -> Bool {
        guard index > 0 else { return true }
        let previous = characters[index - 1]
        guard let currentCharacter = characters[index].unicodeScalars.first else { return false }
        if previous.isLowercase && currentCharacter.properties.isUppercase {
            return true
        }
        return !previous.isLetter && !previous.isNumber
    }
}

enum FileFinder {
    static func files(root: URL) -> [FinderFile] {
        ProjectFileFilter.files(root: root)
    }
}

@MainActor
@Observable
final class FileFinderModel {
    var query = "" {
        didSet { refresh() }
    }
    private(set) var results: [FinderResult] = []
    private(set) var files: [FinderFile] = []
    private var openURLs: [URL] = []
    var selection = 0

    var selectedFile: FinderFile? {
        guard results.indices.contains(selection) else { return nil }
        return results[selection].file
    }

    func load(root: URL, openURLs: [URL] = []) {
        self.openURLs = openURLs
        files = FileFinder.files(root: root)
        refresh()
    }

    func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(selection + offset, 0), results.count - 1)
    }

    private func refresh() {
        results = FuzzyMatcher.rank(files, query: query, openURLs: openURLs)
        selection = 0
    }
}
