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

    static func files(root: URL) -> [FinderFile] {
        let rootURL = root.standardizedFileURL
        let rootPath = rootURL.path
        var files: [FinderFile] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return files }

        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = url.lastPathComponent
            let extensionName = url.pathExtension.lowercased()

            if values?.isDirectory == true {
                if isExcludedDirectory(name) {
                    enumerator.skipDescendants()
                    continue
                }
                if values?.isPackage == true || isBundle(name) {
                    enumerator.skipDescendants()
                } else {
                    continue
                }
            }
            if isExcludedDirectory(name) {
                enumerator.skipDescendants()
                continue
            }

            let path = url.standardizedFileURL.path
            let relative = path.hasPrefix(rootPath + "/")
                ? String(path.dropFirst(rootPath.count + 1))
                : name
            files.append(FinderFile(url: url.standardizedFileURL, name: name, relativePath: relative))
        }

        return files
    }

    static func isExcludedDirectory(_ name: String) -> Bool {
        if name.hasPrefix(".") { return true }
        if excludedDirectories.contains(name) { return true }
        let extensionName = (name as NSString).pathExtension.lowercased()
        return extensionName == "xcodeproj" || extensionName == "xcworkspace"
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
