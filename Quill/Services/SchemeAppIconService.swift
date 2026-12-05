import AppKit
import Foundation
import SwiftUI

struct SchemeAppIcon: @unchecked Sendable {
    let image: NSImage?
}

enum SchemeAppIconService {
    private actor Cache {
        var values: [String: SchemeAppIcon] = [:]

        func value(for key: String) -> SchemeAppIcon? {
            values[key]
        }

        func store(_ value: SchemeAppIcon, for key: String) {
            values[key] = value
        }
    }

    private static let cache = Cache()

    static func icon(
        container: XcodeContainer,
        scheme: String,
        destination: Destination,
        refresh: Bool = false
    ) async -> SchemeAppIcon {
        let product = try? await BuildService().appProduct(
            container: container,
            scheme: scheme,
            destination: destination
        )
        let platform = destination.platform
        guard let product else {
            return SchemeAppIcon(image: assetIcon(for: container, platform: platform))
        }
        let key = product.appURL.standardizedFileURL.path
        if refresh == false, let cached = await cache.value(for: key) {
            return cached
        }
        let result = SchemeAppIcon(
            image: icon(
                for: product.appURL,
                derivedData: BuildService().derivedDataPath(for: container),
                platform: platform
            ) ?? assetIcon(for: container, platform: platform)
        )
        await cache.store(result, for: key)
        return result
    }

    private static func icon(for product: URL, derivedData: URL, platform: Destination.Platform) -> NSImage? {
        guard FileManager.default.fileExists(atPath: product.path) else { return nil }
        if platform == .macOS {
            return NSWorkspace.shared.icon(forFile: product.path)
        }
        let plistURL = product.appendingPathComponent("Info.plist")
        let plist = (try? Data(contentsOf: plistURL))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let names = plist.flatMap(iconNames) ?? []
        var candidates = pngs(in: product, matching: names, recursive: false)
        if candidates.isEmpty {
            let intermediates = derivedData
                .appendingPathComponent("Build", isDirectory: true)
                .appendingPathComponent("Intermediates.noindex", isDirectory: true)
            candidates = pngs(in: intermediates, matching: names, recursive: true)
        }
        guard let best = largest(candidates), let image = NSImage(contentsOf: best) else { return nil }
        return masked(image)
    }

    private static func iconNames(in plist: [String: Any]) -> Set<String> {
        var names: Set<String> = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            guard let icons = plist[key] as? [String: Any],
                  let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] else { continue }
            if let files = primary["CFBundleIconFiles"] as? [String] {
                for file in files {
                    names.insert(iconBase(file))
                }
            }
            if let name = primary["CFBundleIconName"] as? String {
                names.insert(iconBase(name))
            }
        }
        return names
    }

    private static func iconBase(_ name: String) -> String {
        var base = (name as NSString).deletingPathExtension
        for suffix in ["~ipad", "~iphone", "~tv", "~watch", "~vision", "@2x", "@3x"] {
            if base.hasSuffix(suffix) {
                base.removeLast(suffix.count)
            }
        }
        return base
    }

    private static func pngs(in directory: URL, matching names: Set<String>, recursive: Bool) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = recursive
            ? [.skipsHiddenFiles]
            : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: options
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "png" else { continue }
            let base = iconBase(url.lastPathComponent)
            guard names.contains(where: { name in base.hasPrefix(name) || name.hasPrefix(base) }) else { continue }
            result.append(url)
        }
        return result
    }

    static func assetIcon(for container: XcodeContainer, platform: Destination.Platform) -> NSImage? {
        guard let image = assetIcon(in: container.rootURL) else { return nil }
        return platform == .macOS ? image : masked(image)
    }

    private static func assetIcon(in root: URL) -> NSImage? {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return nil }
        let skipped: Set<String> = [
            "DerivedData", "SourcePackages", ".build", "build", "Pods", "Carthage", "node_modules", ".git"
        ]
        var fallback: NSImage?
        for case let url as URL in enumerator {
            if skipped.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            let name = url.deletingPathExtension().lastPathComponent
            switch url.pathExtension.lowercased() {
            case "appiconset":
                guard name == "AppIcon" else { continue }
                let images = (try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.fileSizeKey]
                )) ?? []
                let pngs = images.filter { $0.pathExtension.lowercased() == "png" }
                if let best = largest(pngs), let image = NSImage(contentsOf: best) {
                    return image
                }
            case "icon":
                guard let image = iconComposerIcon(at: url) else { continue }
                if name == "AppIcon" { return image }
                if fallback == nil { fallback = image }
            default:
                continue
            }
        }
        return fallback
    }

    private static func iconComposerIcon(at bundle: URL) -> NSImage? {
        let manifest = bundle.appendingPathComponent("icon.json")
        guard let data = try? Data(contentsOf: manifest),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let side: CGFloat = 1024
        let rect = NSRect(x: 0, y: 0, width: side, height: side)
        let output = NSImage(size: rect.size)
        output.lockFocus()
        guard NSGraphicsContext.current != nil else {
            output.unlockFocus()
            return nil
        }
        drawIconBackground(json, in: rect)
        let assets = bundle.appendingPathComponent("Assets", isDirectory: true)
        for group in json["groups"] as? [[String: Any]] ?? [] {
            for layer in group["layers"] as? [[String: Any]] ?? [] {
                guard let name = layer["image-name"] as? String,
                      let image = NSImage(contentsOf: assets.appendingPathComponent(name)) else { continue }
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            }
        }
        output.unlockFocus()
        return output
    }

    private static func drawIconBackground(_ json: [String: Any], in rect: NSRect) {
        guard let specializations = json["fill-specializations"] as? [[String: Any]],
              let value = specializations.first(where: { $0["appearance"] == nil })?["value"] as? [String: Any]
        else { return }
        if let gradient = value["linear-gradient"] as? [String] {
            let colors = gradient.compactMap(iconColor)
            guard colors.count >= 2 else { return }
            let orientation = value["orientation"] as? [String: Any]
            let start = iconPoint(orientation?["start"], in: rect, fallback: CGPoint(x: 0.5, y: 1))
            let stop = iconPoint(orientation?["stop"], in: rect, fallback: CGPoint(x: 0.5, y: 0))
            NSGradient(colors: colors)?.draw(from: start, to: stop, options: [])
            return
        }
        if let single = value["color"] as? String, let color = iconColor(single) {
            color.setFill()
            rect.fill()
        }
    }

    private static func iconPoint(_ value: Any?, in rect: NSRect, fallback: CGPoint) -> CGPoint {
        guard let point = value as? [String: Any],
              let x = point["x"] as? Double,
              let y = point["y"] as? Double else { return fallback }
        return CGPoint(x: rect.minX + x * rect.width, y: rect.maxY - y * rect.height)
    }

    private static func iconColor(_ value: String) -> NSColor? {
        var text = value
        if let colon = text.firstIndex(of: ":") {
            text = String(text[text.index(after: colon)...])
        }
        let parts = text.split(separator: ",").compactMap {
            Double($0.trimmingCharacters(in: .whitespaces))
        }
        guard parts.count >= 3 else { return nil }
        let alpha = parts.count > 3 ? parts[3] : 1
        return NSColor(
            srgbRed: parts[0],
            green: parts[1],
            blue: parts[2],
            alpha: alpha
        )
    }

    private static func largest(_ urls: [URL]) -> URL? {
        urls.max { lhs, rhs in
            let left = weight(lhs)
            let right = weight(rhs)
            if left.pixels != right.pixels { return left.pixels < right.pixels }
            return left.bytes < right.bytes
        }
    }

    private static func weight(_ url: URL) -> (pixels: Int, bytes: Int) {
        let data = try? Data(contentsOf: url)
        let pixels = data.flatMap { NSBitmapImageRep(data: $0) }
            .map { $0.pixelsWide * $0.pixelsHigh } ?? 0
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return (pixels, bytes)
    }

    private static func masked(_ image: NSImage) -> NSImage? {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        let output = NSImage(size: image.size)
        output.lockFocus()
        guard let context = NSGraphicsContext.current?.cgContext else {
            output.unlockFocus()
            return nil
        }
        let inset = side * 0.06
        let artwork = CGRect(
            x: inset,
            y: inset,
            width: image.size.width - inset * 2,
            height: image.size.height - inset * 2
        )
        let radius = min(artwork.width, artwork.height) * 0.2237
        context.saveGState()
        context.addPath(Path(roundedRect: artwork, cornerRadius: radius, style: .continuous).cgPath)
        context.clip()
        image.draw(in: artwork, from: NSRect(origin: .zero, size: image.size), operation: .sourceOver, fraction: 1)
        context.restoreGState()
        output.unlockFocus()
        return output
    }
}
