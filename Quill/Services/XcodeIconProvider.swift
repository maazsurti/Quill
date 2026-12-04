import AppKit
import Foundation

@MainActor
enum XcodeIconProvider {
    private static var cache: [String: NSImage?] = [:]

    private static let bundles: [Bundle?] = {
        guard let contents = XcodeLocation.contents else { return [nil, nil] }
        let root = contents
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
        let image = loaded.map(resized)
        cache[spec.name] = image
        return image
    }

    static func packageImage() -> NSImage? {
        let name = "swift-package"
        if let stored = cache[name] { return stored }
        let image = packageBundle?.image(forResource: name).map(resized)
        cache[name] = image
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
