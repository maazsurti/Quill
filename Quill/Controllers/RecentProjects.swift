import Foundation
import Observation

@MainActor
@Observable
final class RecentProjects {
    static let shared = RecentProjects()

    private static let storageKey = "Quill.recentProjects"

#if DEBUG
    private static let debugSuffix = ".debug"
#else
    private static let debugSuffix = ""
#endif

    private static let suiteName = Bundle.main.bundleIdentifier.map { $0 + debugSuffix }

    @ObservationIgnored private let defaults: UserDefaults

    private(set) var urls: [URL] = []

    private init() {
        defaults = UserDefaults(suiteName: Self.suiteName) ?? .standard
        let stored = defaults.stringArray(forKey: Self.storageKey) ?? []
        urls = Array(stored.prefix(10).map { URL(fileURLWithPath: $0) })
    }

    func record(_ url: URL) {
        let standardized = url.standardizedFileURL
        var list = urls.filter { $0.standardizedFileURL.path != standardized.path }
        list.insert(standardized, at: 0)
        urls = Array(list.prefix(10))
        persist()
    }

    func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        urls.removeAll { $0.standardizedFileURL.path == path }
        persist()
    }

    private func persist() {
        defaults.set(urls.map(\.path), forKey: Self.storageKey)
    }
}
