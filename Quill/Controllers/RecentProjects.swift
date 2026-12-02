import Foundation
import Observation

@MainActor
@Observable
final class RecentProjects {
    static let shared = RecentProjects()

    private static let storageKey = "Quill.recentProjects"

    private(set) var urls: [URL] = []

    private init() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.storageKey) ?? []
        let existing = stored.compactMap { path -> URL? in
            FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        urls = Array(existing.prefix(10))
        if existing.map(\.path) != stored {
            persist()
        }
    }

    func record(_ url: URL) {
        let standardized = url.standardizedFileURL
        var list = urls.filter { $0.standardizedFileURL.path != standardized.path }
        list.insert(standardized, at: 0)
        urls = Array(list.prefix(10))
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(urls.map(\.path), forKey: Self.storageKey)
    }
}
