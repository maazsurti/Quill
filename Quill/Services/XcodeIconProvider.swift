import AppKit
import Foundation

@MainActor
enum XcodeIconProvider {
    private static var cache: [String: NSImage?] = [:]

    private static let bundles: [Bundle?] = {
        guard let root = XcodeLocation.contents else { return [nil, nil] }
        return [
            Bundle(path: root.appendingPathComponent("Frameworks/IDEKit.framework").path),
            Bundle(path: root.appendingPathComponent("SharedFrameworks/DVTUserInterfaceKit.framework").path)
        ]
    }()

    private static let packageBundle: Bundle? = {
        guard let contents = XcodeLocation.contents else { return nil }
        return Bundle(path: contents.deletingLastPathComponent().path)
    }()

    static func image(for kind: SchemeKind) -> NSImage? {
        let spec = asset(for: kind)
        if let stored = cache[spec.name] { return stored }
        let loaded = bundles[spec.bundle]?.image(forResource: spec.name)
        let image = loaded.map { resized($0) }
        cache[spec.name] = image
        return image
    }

    static func packageImage() -> NSImage? {
        let name = "swift-package"
        if let stored = cache[name] { return stored }
        let image = packageBundle?.image(forResource: name).map { resized($0) }
        cache[name] = image
        return image
    }

    static func templateImage(for template: NewProjectTemplateKind, platform: NewProjectPlatform) -> NSImage? {
        let bundle: Bundle?
        let name: String
        switch template {
        case .app:
            switch platform {
            case .multiplatform, .iOS, .macOS:
                bundle = bundles[0]
                name = "app"
            case .watchOS, .tvOS, .visionOS:
                return nil
            }
        case .framework:
            bundle = bundles[0]
            name = "framework"
        case .package:
            bundle = packageBundle
            name = "swift-package"
        }
        let key = "template.\(name).64"
        if let stored = cache[key] { return stored }
        let image = bundle?.image(forResource: name).map { resized($0, size: 64) }
        cache[key] = image
        return image
    }

    private static func resized(_ image: NSImage, size: CGFloat = 16) -> NSImage {
        let target = NSSize(width: size, height: size)
        let pixels = Int(size * 2)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = target
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: target))
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: target)
        result.isTemplate = image.isTemplate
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
