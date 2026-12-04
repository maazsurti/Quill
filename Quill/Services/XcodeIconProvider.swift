import AppKit
import Foundation

@MainActor
enum XcodeIconProvider {
    private static var cache: [String: NSImage?] = [:]

    private static let contentsPath: String? = {
        let developer: String
        if let override = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !override.isEmpty {
            developer = override
        } else {
            let linked = URL(fileURLWithPath: "/var/db/xcode_select_link").resolvingSymlinksInPath().path
            if FileManager.default.fileExists(atPath: linked) {
                developer = linked
            } else if let xcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") {
                developer = xcode.appendingPathComponent("Contents/Developer").path
            } else {
                developer = ""
            }
        }
        var url = URL(fileURLWithPath: developer).standardizedFileURL
        while url.path != "/" && url.lastPathComponent != "Contents" {
            url = url.deletingLastPathComponent()
        }
        return url.lastPathComponent == "Contents" ? url.path : nil
    }()

    private static let bundles: [Bundle?] = {
        guard let contents = contentsPath else { return [nil, nil] }
        let root = URL(fileURLWithPath: contents)
        return [
            Bundle(path: root.appendingPathComponent("Frameworks/IDEKit.framework").path),
            Bundle(path: root.appendingPathComponent("SharedFrameworks/DVTUserInterfaceKit.framework").path)
        ]
    }()

    static func image(for kind: SchemeKind) -> NSImage? {
        let spec = asset(for: kind)
        if let stored = cache[spec.name] { return stored }
        let loaded = bundles[spec.bundle]?.image(forResource: spec.name)
        let image = loaded.map(resized)
        cache[spec.name] = image
        return image
    }

    private static func resized(_ image: NSImage) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 32,
            pixelsHigh: 32,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: size)
        result.addRepresentation(rep)
        return result
    }

    private static func asset(for kind: SchemeKind) -> (bundle: Int, name: String) {
        switch kind {
        case let .application(platform):
            switch platform {
            case .iOS, .macOS, .visionOS:
                return (0, "app")
            case .tvOS:
                return (1, "DVTNavTvOSApplication")
            case .watchOS:
                return (1, "DVTNavWatchOSApplication")
            }
        case .appClip:
            return (0, "ioswithwatchapp")
        case .watchApplication:
            return (1, "DVTNavWatchOSApplication")
        case .appExtension:
            return (1, "DVTNavXPCService")
        case .widgetExtension:
            return (1, "doc-widget")
        case .framework:
            return (0, "framework")
        case .staticLibrary, .dynamicLibrary:
            return (1, "DVTNavFramework")
        case .commandLineTool:
            return (0, "toolchain_12x12")
        case .unitTests, .uiTests:
            return (0, "unittest")
        case .aggregate, .other:
            return (1, "DVTNavTarget")
        case .package:
            return (1, "DVTNavPackage")
        }
    }
}
