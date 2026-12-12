import Foundation

enum ProjectFileFilter {
    static let excludedDirectories: Set<String> = [
        "__pycache__", "node_modules", "DerivedData", "build", "Pods", "Carthage", "xcuserdata",
    ]

    static let bundleExtensions: Set<String> = [
        "xcassets", "appiconset", "imageset", "colorset", "dataset", "bundle", "framework", "app", "playground",
    ]

    static let sourceExtensions: Set<String> = [
        "swift", "m", "mm", "h", "plist", "json", "xcconfig", "md",
    ]

    static func files(root: URL, prefix: String = "") -> [FinderFile] {
        let rootURL = root.standardizedFileURL
        let rootPath = rootURL.path
        var files: [FinderFile] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: []
        ) else { return files }

        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = url.lastPathComponent
            let isDirectory = values?.isDirectory == true

            if isExcludedDirectory(name) {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            if isDirectory {
                if values?.isPackage == true || isBundle(name) {
                    enumerator.skipDescendants()
                } else {
                    continue
                }
            }

            let path = url.standardizedFileURL.path
            let relative = path.hasPrefix(rootPath + "/")
                ? String(path.dropFirst(rootPath.count + 1))
                : name
            let displayPath = prefix.isEmpty ? relative : "\(prefix)/\(relative)"
            files.append(FinderFile(url: url.standardizedFileURL, name: name, relativePath: displayPath))
        }

        return files
    }

    static func isExcludedDirectory(_ name: String) -> Bool {
        if name.hasPrefix(".") { return true }
        if excludedDirectories.contains(name) { return true }
        let extensionName = (name as NSString).pathExtension.lowercased()
        return extensionName == "xcodeproj" || extensionName == "xcworkspace"
    }

    static func isExcludedFromWatch(relativePath: String) -> Bool {
        if relativePath.isEmpty { return true }
        return (relativePath as NSString).pathComponents.contains {
            $0.hasPrefix(".") || excludedDirectories.contains($0) || $0 == "SourcePackages" || $0 == "Package.resolved"
        }
    }

    static func isHidden(_ name: String) -> Bool {
        name.hasPrefix(".")
    }

    static func isBundle(_ name: String) -> Bool {
        bundleExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func isSourceFile(_ file: FinderFile) -> Bool {
        sourceExtensions.contains(file.url.pathExtension.lowercased())
    }
}
