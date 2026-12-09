import Foundation

struct AssetCatalog: Sendable {
    struct Group: Identifiable, Sendable {
        let id: String
        let name: String
        let assets: [Asset]
    }

    struct Asset: Identifiable, Sendable {
        struct Image: Identifiable, Sendable {
            let id: String
            let url: URL
            let scale: String?
            let idiom: String?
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
            if let image = images.max(by: { AssetCatalog.scaleRank($0.scale) < AssetCatalog.scaleRank($1.scale) }) {
                return image.url
            }
            return files.first { AssetCatalog.isImageFile($0) }
        }
    }

    let url: URL
    let groups: [Group]

    var assetCount: Int { groups.reduce(0) { $0 + $1.assets.count } }

    static func load(url: URL) -> AssetCatalog {
        let root = url.standardizedFileURL
        var buckets: [String: [Asset]] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return AssetCatalog(url: root, groups: [])
        }

        for case let entry as URL in enumerator {
            let ext = entry.pathExtension.lowercased()
            guard setExtensions.contains(ext) else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            enumerator.skipDescendants()

            let asset = makeAsset(at: entry, kind: kind(for: ext))
            buckets[relativeParent(of: entry, root: root), default: []].append(asset)
        }

        let groups = buckets.map { path, assets in
            Group(
                id: path.isEmpty ? "/" : path,
                name: path.isEmpty ? "Assets" : path,
                assets: assets.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            )
        }
        .sorted { lhs, rhs in
            if lhs.id == "/" { return true }
            if rhs.id == "/" { return false }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return AssetCatalog(url: root, groups: groups)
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
            guard let filename = item["filename"] as? String else { continue }
            let fileURL = url.appendingPathComponent(filename)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            images.append(Asset.Image(
                id: "\(url.path)#image\(index)",
                url: fileURL,
                scale: item["scale"] as? String,
                idiom: item["idiom"] as? String
            ))
        }
        if images.isEmpty {
            images = files
                .filter { isImageFile($0) }
                .enumerated()
                .map { index, fileURL in
                    Asset.Image(id: "\(url.path)#file\(index)", url: fileURL, scale: nil, idiom: nil)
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
            let appearance = (item["appearances"] as? [[String: Any]])?
                .first
                .flatMap { $0["luminosity"] as? String }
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

    private static func scaleRank(_ scale: String?) -> Int {
        switch scale {
        case "3x": 3
        case "2x": 2
        case "1x": 1
        default: 0
        }
    }

    private static func relativeParent(of url: URL, root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        guard parent != rootPath else { return "" }
        if parent.hasPrefix(rootPath + "/") {
            return String(parent.dropFirst(rootPath.count + 1))
        }
        return parent
    }
}
