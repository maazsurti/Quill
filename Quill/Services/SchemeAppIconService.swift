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
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: container.rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return nil }
        var catalog: URL?
        let skipped: Set<String> = ["DerivedData", "SourcePackages", ".build", "build", "Pods", "Carthage"]
        for case let url as URL in enumerator {
            if skipped.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            if url.pathExtension == "appiconset" && url.deletingPathExtension().lastPathComponent == "AppIcon" {
                catalog = url
                break
            }
        }
        guard let catalog else { return nil }
        let images = (try? manager.contentsOfDirectory(at: catalog, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let candidates = images.filter { $0.pathExtension.lowercased() == "png" }
        guard let best = largest(candidates), let image = NSImage(contentsOf: best) else { return nil }
        return platform == .macOS ? image : masked(image)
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
