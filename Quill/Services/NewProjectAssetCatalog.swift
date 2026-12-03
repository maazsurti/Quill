import Foundation

struct NewProjectAssetCatalog: Sendable {
    let configuration: NewProjectConfiguration

    func write(at catalog: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: catalog, withIntermediateDirectories: true)
        try writeJSON(["info": ["author": "xcode", "version": 1]], to: catalog.appendingPathComponent("Contents.json"))
        try manager.createDirectory(at: catalog.appendingPathComponent("AccentColor.colorset"), withIntermediateDirectories: true)
        try writeJSON([
            "colors": [["idiom": "universal"]],
            "info": ["author": "xcode", "version": 1],
        ], to: catalog.appendingPathComponent("AccentColor.colorset/Contents.json"))

        switch configuration.platform.appIconArtwork {
        case .appIcon:
            try writeAppIcon(in: catalog.appendingPathComponent("AppIcon.appiconset"))
        case .brandAssets:
            try writeBrandAssets(in: catalog.appendingPathComponent("App Icon & Top Shelf Image.brandassets"))
        case .solidImageStack:
            try writeSolidImageStack(in: catalog.appendingPathComponent("AppIcon.solidimagestack"))
        }
    }

    private func writeAppIcon(in url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try writeJSON(["images": images, "info": ["author": "xcode", "version": 1]],
                      to: url.appendingPathComponent("Contents.json"))
    }

    private var images: [[String: Any]] {
        switch configuration.platform {
        case .iOS:
            return iosImages
        case .watchOS:
            return [["idiom": "universal", "platform": "watchos", "size": "1024x1024"]]
        case .multiplatform:
            return iosImages + macImages
        case .macOS:
            return macImages
        case .tvOS, .visionOS:
            return iosImages
        }
    }

    private var iosImages: [[String: Any]] {
        [
            ["idiom": "universal", "platform": "ios", "size": "1024x1024"],
            [
                "appearances": [["appearance": "luminosity", "value": "dark"]],
                "idiom": "universal", "platform": "ios", "size": "1024x1024",
            ],
            [
                "appearances": [["appearance": "luminosity", "value": "tinted"]],
                "idiom": "universal", "platform": "ios", "size": "1024x1024",
            ],
        ]
    }

    private var macImages: [[String: Any]] {
        let sizes = ["16x16", "32x32", "128x128", "256x256", "512x512"]
        var entries: [[String: Any]] = []
        for size in sizes {
            entries.append(["idiom": "mac", "scale": "1x", "size": size])
            entries.append(["idiom": "mac", "scale": "2x", "size": size])
        }
        return entries
    }

    private func writeBrandAssets(in url: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        try writeJSON([
            "assets": [
                ["filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"],
                ["filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"],
            ],
            "info": ["author": "xcode", "version": 1],
        ], to: url.appendingPathComponent("Contents.json"))

        let stack = url.appendingPathComponent("App Icon.imagestack")
        try manager.createDirectory(at: stack, withIntermediateDirectories: true)
        try writeJSON([
            "layers": [
                ["filename": "Front.imagestacklayer"],
                ["filename": "Middle.imagestacklayer"],
                ["filename": "Back.imagestacklayer"],
            ],
            "info": ["author": "xcode", "version": 1],
        ], to: stack.appendingPathComponent("Contents.json"))

        for layer in ["Front", "Middle", "Back"] {
            let directory = stack.appendingPathComponent("\(layer).imagestacklayer")
            let content = directory.appendingPathComponent("Content.imageset")
            try manager.createDirectory(at: content, withIntermediateDirectories: true)
            try writeJSON(["info": ["author": "xcode", "version": 1]], to: directory.appendingPathComponent("Contents.json"))
            try writeJSON([
                "images": [["idiom": "tv", "scale": "1x"]],
                "info": ["author": "xcode", "version": 1],
            ], to: content.appendingPathComponent("Contents.json"))
        }

        let shelf = url.appendingPathComponent("Top Shelf Image.imageset")
        try manager.createDirectory(at: shelf, withIntermediateDirectories: true)
        try writeJSON([
            "images": [["idiom": "tv", "scale": "1x"]],
            "info": ["author": "xcode", "version": 1],
        ], to: shelf.appendingPathComponent("Contents.json"))
    }

    private func writeSolidImageStack(in url: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        try writeJSON([
            "layers": [
                ["filename": "Front.solidimagestacklayer"],
                ["filename": "Middle.solidimagestacklayer"],
                ["filename": "Back.solidimagestacklayer"],
            ],
            "info": ["author": "xcode", "version": 1],
        ], to: url.appendingPathComponent("Contents.json"))

        for layer in ["Front", "Middle", "Back"] {
            let directory = url.appendingPathComponent("\(layer).solidimagestacklayer")
            let content = directory.appendingPathComponent("Content.imageset")
            try manager.createDirectory(at: content, withIntermediateDirectories: true)
            try writeJSON(["info": ["author": "xcode", "version": 1]], to: directory.appendingPathComponent("Contents.json"))
            try writeJSON([
                "images": [["idiom": "vision", "scale": "2x"]],
                "info": ["author": "xcode", "version": 1],
            ], to: content.appendingPathComponent("Contents.json"))
        }
    }

    private func writeJSON(_ object: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        var text = String(decoding: data, as: UTF8.self)
        if !text.hasSuffix("\n") { text += "\n" }
        try Data(text.utf8).write(to: url)
    }
}
