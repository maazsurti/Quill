import Foundation
import Probing

enum FinderFilterScope: String, CaseIterable, Identifiable, Sendable {
    case workspace
    case currentFolder
    case openTabs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .workspace: "Workspace"
        case .currentFolder: "Current File's Folder"
        case .openTabs: "Open Tabs"
        }
    }

    var emptyTitle: String {
        switch self {
        case .workspace: "No Files in Workspace"
        case .currentFolder: "No Files in This Folder"
        case .openTabs: "No Open Files"
        }
    }

    var emptyMessage: String {
        switch self {
        case .workspace: "This workspace has no files."
        case .currentFolder: "The active document's folder has no files."
        case .openTabs: "Open a file to see it here."
        }
    }

    var emptyIcon: String {
        switch self {
        case .workspace: "folder"
        case .currentFolder: "folder"
        case .openTabs: "doc.on.doc"
        }
    }

    init?(argument: String) {
        switch argument {
        case "workspace": self = .workspace
        case "folder": self = .currentFolder
        case "tabs": self = .openTabs
        default: return nil
        }
    }
}

struct FinderFile: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let relativePath: String
    let path: String
    let nameBytes: [UInt8]
    let searchName: [UInt8]
    let searchBase: [UInt8]
    let searchPath: [UInt8]
    let isSource: Bool

    init(url: URL, name: String, relativePath: String) {
        self.url = url
        self.name = name
        self.relativePath = relativePath
        path = url.path
        nameBytes = Array(name.utf8)
        searchName = Array(name.lowercased().utf8)
        searchBase = Array((name as NSString).deletingPathExtension.lowercased().utf8)
        searchPath = Array(relativePath.lowercased().utf8)
        isSource = ProjectFileFilter.sourceExtensions.contains(url.pathExtension.lowercased())
    }

    var id: URL { url }

    static func == (lhs: FinderFile, rhs: FinderFile) -> Bool {
        lhs.url == rhs.url && lhs.relativePath == rhs.relativePath
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(url)
    }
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

        let needle = Array(trimmed.lowercased().utf8)
        var matches: [Match] = []
        matches.reserveCapacity(min(files.count, 1024))
        for file in files {
            if Task.isCancelled { return [] }
            guard let match = fastMatch(file, needle: needle) else { continue }
            matches.append(match)
        }

        return selectTop(matches, limit: resultLimit).map { match in
            FinderResult(
                file: match.file,
                score: match.score,
                nameIndices: match.named ? nameIndices(match.file, needle: needle) : []
            )
        }
    }

    static func sorted(_ files: [FinderFile]) -> [FinderFile] {
        files.sorted { lhs, rhs in
            if lhs.isSource != rhs.isSource { return lhs.isSource }
            if lhs.searchName != rhs.searchName {
                return lhs.searchName.lexicographicallyPrecedes(rhs.searchName)
            }
            return lhs.searchPath.lexicographicallyPrecedes(rhs.searchPath)
        }
    }

    static func emptyResults(sortedFiles: [FinderFile], openURLs: [URL]) -> [FinderResult] {
        var results: [FinderResult] = []
        var seen: Set<String> = []

        for url in openURLs {
            let path = url.standardizedFileURL.path
            guard let file = sortedFiles.first(where: { $0.path == path }),
                  seen.insert(path).inserted
            else { continue }
            results.append(FinderResult(file: file, score: 0, nameIndices: []))
        }

        for file in sortedFiles {
            guard results.count < resultLimit else { break }
            guard seen.insert(file.path).inserted else { continue }
            results.append(FinderResult(file: file, score: 0, nameIndices: []))
        }
        return results
    }

    private typealias Match = (file: FinderFile, score: Int, named: Bool)

    private static func fastMatch(_ file: FinderFile, needle: [UInt8]) -> Match? {
        let name = file.searchName

        if file.searchBase == needle || name == needle {
            return (file, tierBase(1), true)
        }

        if name.starts(with: needle) {
            return (file, tierBase(2), true)
        }

        if let start = contiguousStart(needle, in: name) {
            let boundary = isBoundary(file.nameBytes, at: start)
            let position = max(0, 20_000 - start * 10)
            return (file, tierBase(3) + (boundary ? 60_000 : 0) + position, true)
        }

        if let hit = subsequenceScore(needle, in: name, boundaries: file.nameBytes) {
            return (file, tierBase(4) + subscore(hit.score), true)
        }

        if let hit = subsequenceScore(needle, in: file.searchPath, boundaries: file.searchPath) {
            return (file, tierBase(5) + (hit.contiguous ? 50_000 : 0) + subscore(hit.score), false)
        }
        return nil
    }

    private static func selectTop(_ matches: [Match], limit: Int) -> [Match] {
        guard matches.count > limit else {
            return matches.sorted(by: ranksBefore)
        }
        let cutoff = matches.map(\.score).sorted(by: >)[limit - 1]
        var chosen: [Match] = []
        var boundary: [Match] = []
        chosen.reserveCapacity(limit)
        for match in matches {
            if match.score > cutoff {
                chosen.append(match)
            } else if match.score == cutoff {
                boundary.append(match)
            }
        }
        boundary.sort(by: ranksBefore)
        let room = limit - chosen.count
        if room > 0 {
            chosen.append(contentsOf: boundary.prefix(room))
        }
        return chosen.sorted(by: ranksBefore)
    }

    private static func ranksBefore(_ lhs: Match, _ rhs: Match) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.file.nameBytes.count != rhs.file.nameBytes.count {
            return lhs.file.nameBytes.count < rhs.file.nameBytes.count
        }
        if lhs.file.searchName != rhs.file.searchName {
            return lhs.file.searchName.lexicographicallyPrecedes(rhs.file.searchName)
        }
        return lhs.file.searchPath.lexicographicallyPrecedes(rhs.file.searchPath)
    }

    private static func nameIndices(_ file: FinderFile, needle: [UInt8]) -> [Int] {
        guard file.nameBytes.count == file.name.count else {
            return match(String(decoding: needle, as: UTF8.self), in: file.name)?.indices ?? []
        }
        var indices: [Int] = []
        indices.reserveCapacity(needle.count)
        var cursor = 0
        for byte in needle {
            guard let found = firstIndex(byte, in: file.searchName, from: cursor) else { return [] }
            indices.append(found)
            cursor = found + 1
        }
        return indices
    }

    private static func tierBase(_ tier: Int) -> Int {
        6_000_000 - tier * 1_000_000
    }

    private static func subscore(_ value: Int) -> Int {
        min(max(value, -99_999), 99_999)
    }

    private static func contiguousStart(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        let first = needle[0]
        let last = haystack.count - needle.count
        var start = 0
        while start <= last {
            if haystack[start] == first {
                var offset = 1
                while offset < needle.count, haystack[start + offset] == needle[offset] {
                    offset += 1
                }
                if offset == needle.count { return start }
            }
            start += 1
        }
        return nil
    }

    private static func subsequenceScore(
        _ needle: [UInt8],
        in haystack: [UInt8],
        boundaries: [UInt8]
    ) -> (score: Int, contiguous: Bool)? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        var score = 0
        var cursor = 0
        var previous = -2
        var first = -1
        var contiguous = true
        for byte in needle {
            guard let found = firstIndex(byte, in: haystack, from: cursor) else { return nil }
            if first < 0 { first = found }
            if found != previous + 1 { contiguous = false }
            score += 10
            if found == previous + 1 {
                score += 15
            } else {
                score -= min(found - cursor, 20)
            }
            if isBoundary(boundaries, at: found) {
                score += 25
            }
            previous = found
            cursor = found + 1
        }
        if first == 0 { score += 40 }
        score -= haystack.count / 4
        return (score, contiguous)
    }

    private static func firstIndex(_ byte: UInt8, in haystack: [UInt8], from start: Int) -> Int? {
        var index = start
        while index < haystack.count {
            if haystack[index] == byte { return index }
            index += 1
        }
        return nil
    }

    private static func isBoundary(_ bytes: [UInt8], at index: Int) -> Bool {
        guard index > 0 else { return true }
        guard index < bytes.count else { return false }
        let previous = bytes[index - 1]
        let current = bytes[index]
        if previous >= 0x61, previous <= 0x7A, current >= 0x41, current <= 0x5A {
            return true
        }
        if previous >= 0x30, previous <= 0x39 { return false }
        if previous >= 0x41, previous <= 0x5A { return false }
        if previous >= 0x61, previous <= 0x7A { return false }
        return true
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

    private static func emptyQueryOrder(_ files: [FinderFile], openURLs: [URL]) -> [FinderResult] {
        emptyResults(sortedFiles: sorted(files), openURLs: openURLs)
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
        didSet {
            Probe.debug("finder", "query edited", fields: [ProbeField("queryLength", query.count)])
            refresh()
        }
    }
    var scope: FinderFilterScope = .workspace {
        didSet {
            guard scope != oldValue else { return }
            selection = 0
            refresh()
        }
    }
    private(set) var results: [FinderResult] = []
    private(set) var isIndexing = true
    private(set) var isScopeEmpty = false
    var selection = 0

    private let index: FinderIndexStore
    private var openFiles: [FinderFile] = []
    private var openURLs: [URL] = []
    private var activeFileURL: URL?
    private var searchTask: Task<Void, Never>?

    var selectedFile: FinderFile? {
        guard results.indices.contains(selection) else { return nil }
        return results[selection].file
    }

    init(index: FinderIndexStore) {
        self.index = index
        index.onUpdate = { [weak self] in self?.indexDidChange() }
        indexDidChange()
    }

    func load(openFiles: [FinderFile], activeFileURL: URL?) {
        self.openFiles = openFiles
        self.openURLs = openFiles.map(\.url)
        self.activeFileURL = activeFileURL
        indexDidChange()
    }

    func waitForSearch() async {
        await searchTask?.value
    }

    func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(selection + offset, 0), results.count - 1)
    }

    private func indexDidChange() {
        isIndexing = index.snapshot == nil
        refresh()
    }

    private func scopedFiles(in snapshot: FinderSnapshot) -> [FinderFile] {
        switch scope {
        case .workspace:
            return snapshot.files
        case .currentFolder:
            guard let folder = activeFileURL?.deletingLastPathComponent().standardizedFileURL else {
                return []
            }
            let prefix = folder.path + "/"
            return snapshot.files.filter { $0.path.hasPrefix(prefix) }
        case .openTabs:
            return openFiles
        }
    }

    private func refresh() {
        let cancelledPending = searchTask != nil
        searchTask?.cancel()
        searchTask = nil
        Probe.debug("finder", "refresh start", fields: [
            ProbeField("queryLength", query.count),
            ProbeField("cancelledPending", cancelledPending),
        ])
        guard let snapshot = index.snapshot else {
            Probe.debug("finder", "refresh no snapshot", fields: [ProbeField("queryLength", query.count)])
            results = []
            isScopeEmpty = true
            return
        }

        var files: [FinderFile] = []
        Probe.scoped("finder", fields: [ProbeField("queryLength", query.count)]).measure("refresh scope") {
            files = scopedFiles(in: snapshot)
        }
        isScopeEmpty = files.isEmpty
        let query = self.query
        let refreshScope = scope
        let openURLs = self.openURLs
        let fileCount = files.count
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            let sortedFiles = scope == .workspace ? snapshot.alphabetical : FuzzyMatcher.sorted(files)
            var emptyResults: [FinderResult] = []
            Probe.scoped("finder", fields: [ProbeField("queryLength", query.count)]).measure("refresh empty results") {
                emptyResults = FuzzyMatcher.emptyResults(sortedFiles: sortedFiles, openURLs: openURLs)
            }
            Probe.debug("finder", "refresh empty publish", fields: [
                ProbeField("queryLength", query.count),
                ProbeField("resultCount", emptyResults.count),
            ])
            results = emptyResults
            selection = 0
            return
        }

        searchTask = Task.detached(priority: .userInitiated) { [weak self] in
            var ranked: [FinderResult] = []
            Probe.scoped("finder", fields: [
                ProbeField("queryLength", query.count),
                ProbeField("fileCount", fileCount),
            ]).measure("rank") {
                ranked = FuzzyMatcher.rank(files, query: query, openURLs: openURLs)
            }
            Probe.debug("finder", "rank done", fields: [
                ProbeField("queryLength", query.count),
                ProbeField("resultCount", ranked.count),
                ProbeField("cancelled", Task.isCancelled),
            ])
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard self.query == query, self.scope == refreshScope else {
                    Probe.debug("finder", "publish dropped stale", fields: [
                        ProbeField("queryLength", query.count),
                        ProbeField("currentLength", self.query.count),
                        ProbeField("resultCount", ranked.count),
                    ])
                    return
                }
                Probe.debug("finder", "publish", fields: [
                    ProbeField("queryLength", query.count),
                    ProbeField("resultCount", ranked.count),
                ])
                self.results = ranked
                self.selection = 0
                self.searchTask = nil
            }
        }
    }
}
