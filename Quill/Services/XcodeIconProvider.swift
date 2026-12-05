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
        guard let spec = asset(for: kind) else { return nil }
        if let stored = cache[spec.name] { return stored }
        let loaded = bundles[spec.bundle]?.image(forResource: spec.name)
        let image = loaded.map { sized($0) }
        cache[spec.name] = image
        return image
    }

    static func packageImage() -> NSImage? {
        let name = "swift-package"
        if let stored = cache[name] { return stored }
        let image = packageBundle?.image(forResource: name).map { sized($0) }
        cache[name] = image
        return image
    }

    static func projectImage() -> NSImage? {
        let name = "xcode-project_Icon"
        if let stored = cache[name] { return stored }
        let image = bundles[1]?.image(forResource: name).map { sized($0) }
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
        let image = bundle?.image(forResource: name).map { sized($0, size: 64) }
        cache[key] = image
        return image
    }

    private static func sized(_ image: NSImage, size: CGFloat = 16) -> NSImage {
        guard let result = image.copy() as? NSImage else { return image }
        result.size = NSSize(width: size, height: size)
        return result
    }

    private static func asset(for kind: SchemeKind) -> (bundle: Int, name: String)? {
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
            return nil
        case .watchApplication:
            return (1, "DVTNavWatchOSApplication")
        case .appExtension:
            return (1, "doc-system.extension")
        case .widgetExtension:
            return (1, "doc-widget")
        case .framework:
            return (0, "framework")
        case .staticLibrary, .dynamicLibrary:
            return (1, "DVTNavFramework")
        case .commandLineTool:
            return (1, "terminal")
        case .unitTests, .uiTests:
            return (0, "unittest")
        case .aggregate, .other:
            return (1, "DVTNavTarget")
        case .package:
            return (1, "DVTNavPackage")
        }
    }
}
