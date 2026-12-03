import Foundation

enum BuildPaths {
    static func makeResultBundle() -> URL {
        resultBundlesFolder.appendingPathComponent("\(UUID().uuidString).xcresult")
    }

    static func removeOldResultBundles(keeping current: URL) {
        let fileManager = FileManager.default
        let bundles = (try? fileManager.contentsOfDirectory(
            at: resultBundlesFolder,
            includingPropertiesForKeys: [.creationDateKey]
        )) ?? []
        let sorted = bundles.sorted { creationDate(of: $0) > creationDate(of: $1) }
        for bundle in sorted.dropFirst(Constants.keptResultBundles) where bundle != current {
            try? fileManager.removeItem(at: bundle)
        }
    }

    private static var resultBundlesFolder: URL {
        let folder = BuildService.applicationSupportDirectory
            .appendingPathComponent(Constants.resultBundlesFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func creationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }
}

private enum Constants {
    static let resultBundlesFolder = "ResultBundles"
    static let keptResultBundles = 5
}