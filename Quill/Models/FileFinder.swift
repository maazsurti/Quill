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

        let results = files.compactMap { file in
            evaluate(file, query: trimmed)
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

    private static func evaluate(_ file: FinderFile, query: String) -> FinderResult? {
        let needle = query.lowercased()
        let name = file.name
        let haystack = Array(name)
        let lowered = haystack.map { Character(String($0).lowercased()) }
        let needleCharacters = Array(needle)
        let base = (name as NSString).deletingPathExtension.lowercased()

        if base == needle || name.lowercased() == needle {
            return FinderResult(file: file, score: tierBase(1), nameIndices: Array(haystack.indices))
        }

        if name.lowercased().hasPrefix(needle) {
            let indices = Array(0..<needleCharacters.count)
            return FinderResult(file: file, score: tierBase(2), nameIndices: indices)
        }

        if let start = contiguousStart(needleCharacters, in: lowered) {
            let indices = Array(start..<(start + needleCharacters.count))
            let boundary = isBoundary(haystack, at: start)
            let position = max(0, 20_000 - start * 10)
            let bonus = (boundary ? 60_000 : 0) + position
            return FinderResult(file: file, score: tierBase(3) + bonus, nameIndices: indices)
        }

        if let hit = match(needle, in: name) {
            return FinderResult(file: file, score: tierBase(4) + subscore(hit.score), nameIndices: hit.indices)
        }

        let path = file.relativePath.lowercased()
        if path.contains(needle), let hit = match(needle, in: file.relativePath) {
            return FinderResult(file: file, score: tierBase(5) + 50_000 + subscore(hit.score), nameIndices: [])
        }
        if let hit = match(needle, in: file.relativePath) {
            return FinderResult(file: file, score: tierBase(5) + subscore(hit.score), nameIndices: [])
        }
        return nil
    }

    private static func tierBase(_ tier: Int) -> Int {
        6_000_000 - tier * 1_000_000
    }

    private static func subscore(_ value: Int) -> Int {
        min(max(value, -99_999), 99_999)
    }

    private static func contiguousStart(_ needle: [Character], in haystack: [Character]) -> Int? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        for start in 0...(haystack.count - needle.count) {
            var matches = true
            for offset in 0..<needle.count where haystack[start + offset] != needle[offset] {
                matches = false
                break
            }
            if matches { return start }
        }
        return nil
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
    static func files(root: URL, dependencies: [PackageDependency] = []) -> [FinderFile] {
        var files = ProjectFileFilter.files(root: root)
        guard !dependencies.isEmpty else { return files }
        var seen = Set(files.map(\.url))
        for dependency in dependencies {
            guard let checkout = dependency.checkoutURL else { continue }
            for file in ProjectFileFilter.files(root: checkout, prefix: dependency.name)
            where seen.insert(file.url).inserted {
                files.append(file)
            }
        }
        return files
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

    func load(root: URL, openURLs: [URL] = [], dependencies: [PackageDependency] = []) {
        self.openURLs = openURLs
        files = FileFinder.files(root: root, dependencies: dependencies)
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
