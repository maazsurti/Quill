import Foundation

public enum SchemeKind: Sendable {
    public enum Platform: Sendable {
        case iOS
        case macOS
        case tvOS
        case visionOS
        case watchOS
    }

    case application(Platform)
    case appClip
    case watchApplication
    case appExtension
    case widgetExtension
    case framework
    case staticLibrary
    case dynamicLibrary
    case commandLineTool
    case unitTests
    case uiTests
    case aggregate
    case package
    case other

    public var isApp: Bool {
        switch self {
        case .application: true
        default: false
        }
    }

    public var isMacOS: Bool {
        if case .application(.macOS) = self { return true }
        return false
    }

    public var isPackage: Bool {
        if case .package = self { return true }
        return false
    }

    public var isPackageOrLibrary: Bool {
        switch self {
        case .package, .framework, .staticLibrary, .dynamicLibrary: true
        default: false
        }
    }

    public var systemImage: String {
        switch self {
        case let .application(platform):
            switch platform {
            case .iOS: "iphone.gen3"
            case .macOS: "desktopcomputer"
            case .tvOS: "appletv"
            case .visionOS: "visionpro"
            case .watchOS: "applewatch"
            }
        case .appClip: "appclip"
        case .watchApplication: "applewatch"
        case .appExtension: "puzzlepiece.extension"
        case .widgetExtension: "widget.small"
        case .framework: "shippingbox"
        case .staticLibrary: "archivebox"
        case .dynamicLibrary: "cube"
        case .commandLineTool: "terminal"
        case .unitTests: "checkmark.diamond"
        case .uiTests: "checkmark.diamond.fill"
        case .aggregate: "square.stack.3d.up"
        case .package: "swift"
        case .other: "questionmark.app"
        }
    }

    public static func symbol(for schemeName: String, in kinds: [String: SchemeKind] = [:]) -> String {
        if let kind = kinds[schemeName] { return kind.systemImage }
        let name = schemeName.lowercased()
        if name.hasSuffix("package") { return "swift" }
        if name.contains("tool") || name.contains("executable") || name.contains("cli") {
            return "terminal"
        }
        if name.hasSuffix("uitests") || name.hasSuffix("tests") {
            return SchemeKind.unitTests.systemImage
        }
        if name.contains("widget") { return SchemeKind.widgetExtension.systemImage }
        if name.hasSuffix("extension") || name.hasSuffix("intents") || name.hasSuffix("intentsui") || name.hasSuffix("clip") {
            return SchemeKind.appExtension.systemImage
        }
        if name.hasSuffix("kit") || name.hasSuffix("framework") {
            return SchemeKind.framework.systemImage
        }
        return "app"
    }

    public static func kind(
        productType: String,
        targetName: String,
        sdkRoot: String?
    ) -> SchemeKind {
        switch productType {
        case "com.apple.product-type.application",
             "com.apple.product-type.application.messages":
            return .application(platform(for: sdkRoot))
        case "com.apple.product-type.application.on-demand-install-capable":
            return .appClip
        case "com.apple.product-type.application.watchapp",
             "com.apple.product-type.application.watchapp2",
             "com.apple.product-type.application.watchapp2-container":
            return .watchApplication
        case "com.apple.product-type.app-extension",
             "com.apple.product-type.app-extension.messages",
             "com.apple.product-type.app-extension.intents-service",
             "com.apple.product-type.extensionkit-extension",
             "com.apple.product-type.tv-app-extension",
             "com.apple.product-type.watchkit-extension",
             "com.apple.product-type.watchkit2-extension",
             "com.apple.product-type.xcode-extension",
             "com.apple.product-type.xpc-service",
             "com.apple.product-type.system-extension",
             "com.apple.product-type.driver-extension":
            return targetName.lowercased().contains("widget") ? .widgetExtension : .appExtension
        case "com.apple.product-type.framework",
             "com.apple.product-type.framework.static",
             "com.apple.product-type.xcframework":
            return .framework
        case "com.apple.product-type.library.static":
            return .staticLibrary
        case "com.apple.product-type.library.dynamic":
            return .dynamicLibrary
        case "com.apple.product-type.tool",
             "com.apple.product-type.tool.host-build":
            return .commandLineTool
        case "com.apple.product-type.bundle.unit-test",
             "com.apple.product-type.bundle.ocunit-test":
            return .unitTests
        case "com.apple.product-type.bundle.ui-testing":
            return .uiTests
        default:
            return .other
        }
    }

    private static func platform(for sdkRoot: String?) -> Platform {
        let sdk = sdkRoot?.lowercased() ?? ""
        if sdk.contains("iphone") || sdk.contains("ios") { return .iOS }
        if sdk.contains("mac") { return .macOS }
        if sdk.contains("tv") { return .tvOS }
        if sdk.contains("xros") || sdk.contains("vision") { return .visionOS }
        if sdk.contains("watch") { return .watchOS }
        return .iOS
    }
}
