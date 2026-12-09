import Foundation

struct AssetCatalog: Sendable {
    struct Folder: Identifiable, Sendable {
        let id: String
        let name: String
        let url: URL
        let folders: [Folder]
        let assets: [Asset]

        var allAssets: [Asset] { assets + folders.flatMap(\.allAssets) }

        func folder(id: String) -> Folder? {
            if self.id == id { return self }
            for folder in folders {
                if let match = folder.folder(id: id) { return match }
            }
            return nil
        }

        func asset(id: String) -> Asset? {
            if let match = assets.first(where: { $0.id == id }) { return match }
            for folder in folders {
                if let match = folder.asset(id: id) { return match }
            }
            return nil
        }
    }

    struct Asset: Identifiable, Sendable {
        struct Image: Identifiable, Sendable {
            let id: String
            let url: URL?
            let scale: String?
            let idiom: String?
            let appearance: String?
            let size: String?
            let platform: String?
        }

        struct Color: Identifiable, Sendable {
            let id: String
            let red: Double
            let green: Double
            let blue: Double
            let alpha: Double
            let appearance: String?

            var hex: String {
                let r = Int((min(max(red, 0), 1) * 255).rounded())
                let g = Int((min(max(green, 0), 1) * 255).rounded())
                let b = Int((min(max(blue, 0), 1) * 255).rounded())
                return String(format: "#%02X%02X%02X", r, g, b)
            }
        }

        enum Kind: String, Sendable {
            case image = "Image Set"
            case appIcon = "App Icon"
            case color = "Color Set"
            case data = "Data Set"
            case symbol = "Symbol Set"
            case other = "Asset"
        }

        let id: String
        let name: String
        let kind: Kind
        let url: URL
        let images: [Image]
        let colors: [Color]
        let files: [URL]

        var previewURL: URL? {
            if let image = images.compactMap(\.url).max(by: { AssetCatalog.scaleRank($0) < AssetCatalog.scaleRank($1) }) {
                return image
            }
            return files.first { AssetCatalog.isImageFile($0) }
        }
    }

    let url: URL
    let root: Folder

    var assetCount: Int { root.allAssets.count }

    static func load(url: URL) -> AssetCatalog {
        let rootURL = url.standardizedFileURL
        let catalogName = rootURL.deletingPathExtension().lastPathComponent
        var folderPaths: Set<String> = [""]
        var buckets: [String: [Asset]] = [:]

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return AssetCatalog(url: rootURL, root: Folder(
                id: "", name: catalogName, url: rootURL, folders: [], assets: []
            ))
        }

        for case let entry as URL in enumerator {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            let ext = entry.pathExtension.lowercased()
            let relative = relativePath(of: entry, root: rootURL)
            if setExtensions.contains(ext) {
                enumerator.skipDescendants()
                let asset = makeAsset(at: entry, kind: kind(for: ext))
                buckets[parentPath(of: relative), default: []].append(asset)
            } else if !relative.isEmpty {
                folderPaths.insert(relative)
            }
        }

        func buildFolder(_ path: String) -> Folder {
            let childPaths = folderPaths
                .filter { $0 != path && parentPath(of: $0) == path }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            let folders = childPaths.map(buildFolder)
            let assets = (buckets[path] ?? []).sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            let folderURL = path.isEmpty ? rootURL : rootURL.appendingPathComponent(path)
            let name = path.isEmpty ? catalogName : (path as NSString).lastPathComponent
            return Folder(id: path, name: name, url: folderURL, folders: folders, assets: assets)
        }

        return AssetCatalog(url: rootURL, root: buildFolder(""))
    }

    private static let imageSetExtensions: Set<String> = [
        "imageset", "appiconset", "launchimage", "imagestack", "brandassets", "iconset",
        "solidimagestack", "mipmapset", "textureset", "cubetextureset",
    ]

    private static var setExtensions: Set<String> {
        imageSetExtensions.union(["colorset", "dataset", "symbolset"])
    }

    private static func kind(for ext: String) -> Asset.Kind {
        switch ext {
        case "colorset": .color
        case "dataset": .data
        case "symbolset": .symbol
        case "appiconset": .appIcon
        case let value where imageSetExtensions.contains(value): .image
        default: .other
        }
    }

    private static func makeAsset(at url: URL, kind: Asset.Kind) -> Asset {
        let contents = contentsJSON(at: url)
        let files = fileList(in: url)
        let images = imageEntries(in: url, contents: contents, files: files)
        let colors = colorEntries(in: url, contents: contents)
        return Asset(
            id: url.standardizedFileURL.path,
            name: url.deletingPathExtension().lastPathComponent,
            kind: kind,
            url: url,
            images: images,
            colors: colors,
            files: files
        )
    }

    private static func contentsJSON(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents.json")) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func fileList(in url: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return files
            .filter { $0.lastPathComponent != "Contents.json" }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func imageEntries(in url: URL, contents: [String: Any]?, files: [URL]) -> [Asset.Image] {
        var images: [Asset.Image] = []
        for (index, item) in (contents?["images"] as? [[String: Any]] ?? []).enumerated() {
            let filename = item["filename"] as? String
            let fileURL = filename.map { url.appendingPathComponent($0) }
            if let fileURL, !FileManager.default.fileExists(atPath: fileURL.path) { continue }
            let appearance = appearance(in: item)
            guard fileURL != nil
                || item["scale"] != nil
                || item["idiom"] != nil
                || item["size"] != nil
                || item["platform"] != nil
                || appearance != nil else { continue }
            images.append(Asset.Image(
                id: "\(url.path)#image\(index)",
                url: fileURL,
                scale: item["scale"] as? String,
                idiom: item["idiom"] as? String,
                appearance: appearance,
                size: item["size"] as? String,
                platform: item["platform"] as? String
            ))
        }
        if images.isEmpty {
            images = files
                .filter { isImageFile($0) }
                .enumerated()
                .map { index, fileURL in
                    Asset.Image(
                        id: "\(url.path)#file\(index)",
                        url: fileURL,
                        scale: nil,
                        idiom: nil,
                        appearance: nil,
                        size: nil,
                        platform: nil
                    )
                }
        }
        return images
    }

    private static func colorEntries(in url: URL, contents: [String: Any]?) -> [Asset.Color] {
        var colors: [Asset.Color] = []
        for (index, item) in (contents?["colors"] as? [[String: Any]] ?? []).enumerated() {
            guard let color = item["color"] as? [String: Any],
                  let components = color["components"] as? [String: Any],
                  let red = component(components["red"]),
                  let green = component(components["green"]),
                  let blue = component(components["blue"]) else { continue }
            let alpha = component(components["alpha"]) ?? 1
            let appearance = appearance(in: item)
            colors.append(Asset.Color(
                id: "\(url.path)#color\(index)",
                red: red,
                green: green,
                blue: blue,
                alpha: alpha,
                appearance: appearance
            ))
        }
        return colors
    }

    private static func appearance(in item: [String: Any]) -> String? {
        guard let appearances = item["appearances"] as? [[String: Any]],
              let first = appearances.first,
              (first["appearance"] as? String) == "luminosity" else { return nil }
        return first["value"] as? String
    }

    private static func component(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            let value = number.doubleValue
            return value > 1 ? value / 255 : value
        }
        guard let string = value as? String else { return nil }
        if string.lowercased().hasPrefix("0x"), let value = UInt32(string.dropFirst(2), radix: 16) {
            return Double(value) / 255
        }
        guard let value = Double(string) else { return nil }
        return value > 1 ? value / 255 : value
    }

    private static func isImageFile(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "gif", "heic", "webp", "pdf", "svg"]
            .contains(url.pathExtension.lowercased())
    }

    private static func scaleRank(_ url: URL) -> Int {
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        if name.hasSuffix("@3x") { return 3 }
        if name.hasSuffix("@2x") { return 2 }
        return 1
    }

    private static func parentPath(of path: String) -> String {
        guard let index = path.lastIndex(of: "/") else { return "" }
        return String(path[..<index])
    }

    private static func relativePath(of url: URL, root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path != rootPath else { return "" }
        if path.hasPrefix(rootPath + "/") {
            return String(path.dropFirst(rootPath.count + 1))
        }
        return url.lastPathComponent
    }
}
