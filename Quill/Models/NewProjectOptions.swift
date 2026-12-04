import Foundation

public enum NewProjectPlatform: String, CaseIterable, Sendable, Identifiable {
    case multiplatform
    case iOS
    case macOS
    case watchOS
    case tvOS
    case visionOS

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .multiplatform: "Multiplatform"
        case .iOS: "iOS"
        case .macOS: "macOS"
        case .watchOS: "watchOS"
        case .tvOS: "tvOS"
        case .visionOS: "visionOS"
        }
    }

    public var sdkroot: String {
        switch self {
        case .multiplatform: "auto"
        case .iOS: "iphoneos"
        case .macOS: "macosx"
        case .watchOS: "watchos"
        case .tvOS: "appletvos"
        case .visionOS: "xros"
        }
    }

    public var supportedPlatforms: String {
        switch self {
        case .multiplatform: "iphoneos iphonesimulator macosx xros xrsimulator"
        case .iOS: "iphoneos iphonesimulator"
        case .macOS: "macosx"
        case .watchOS: "watchos watchsimulator"
        case .tvOS: "appletvos appletvsimulator"
        case .visionOS: "xros xrsimulator"
        }
    }

    public var deploymentKey: String {
        switch self {
        case .multiplatform, .iOS: "IPHONEOS_DEPLOYMENT_TARGET"
        case .macOS: "MACOSX_DEPLOYMENT_TARGET"
        case .watchOS: "WATCHOS_DEPLOYMENT_TARGET"
        case .tvOS: "TVOS_DEPLOYMENT_TARGET"
        case .visionOS: "XROS_DEPLOYMENT_TARGET"
        }
    }

    public var destination: String {
        switch self {
        case .multiplatform, .iOS: "iOS"
        case .macOS: "macOS"
        case .watchOS: "watchOS"
        case .tvOS: "tvOS"
        case .visionOS: "visionOS"
        }
    }

    public var deviceFamilies: String? {
        switch self {
        case .iOS: "1,2"
        case .macOS: nil
        case .watchOS: "4"
        case .tvOS: "3"
        case .visionOS: "7"
        case .multiplatform: "1,2,7"
        }
    }

    public var supportsUITests: Bool {
        self != .visionOS
    }

    public var appIconArtwork: AppIconArtwork {
        switch self {
        case .iOS, .macOS, .multiplatform, .watchOS: .appIcon
        case .tvOS: .brandAssets
        case .visionOS: .solidImageStack
        }
    }
}

public enum NewProjectInterface: String, CaseIterable, Sendable, Identifiable {
    case swiftUI
    case uiKit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .swiftUI: "SwiftUI"
        case .uiKit: "UIKit"
        }
    }

    public static func available(
        for platform: NewProjectPlatform,
        template: NewProjectTemplateKind
    ) -> [NewProjectInterface] {
        guard template == .app, platform == .iOS || platform == .tvOS else { return [.swiftUI] }
        return [.swiftUI, .uiKit]
    }
}

public enum AppIconArtwork: Sendable {
    case appIcon
    case brandAssets
    case solidImageStack

    public var assetName: String {
        switch self {
        case .appIcon: "AppIcon"
        case .brandAssets: "App Icon \u{26} Top Shelf Image"
        case .solidImageStack: "AppIcon"
        }
    }
}

public enum NewProjectTemplateKind: String, CaseIterable, Sendable, Identifiable {
    case app
    case framework
    case package

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .app: "App"
        case .framework: "Framework"
        case .package: "Swift Package"
        }
    }

    public var summary: String {
        switch self {
        case .app: "An app with a SwiftUI interface."
        case .framework: "A library other apps can link against."
        case .package: "A library that other packages depend on."
        }
    }

    public var symbol: String {
        switch self {
        case .app: "app"
        case .framework: "square.stack.3d.up"
        case .package: "shippingbox"
        }
    }

    public static func available(on platform: NewProjectPlatform) -> [NewProjectTemplateKind] {
        switch platform {
        case .multiplatform: [.app, .package]
        default: [.app, .framework]
        }
    }

    public var supportsStorage: Bool { self == .app }

    public var supportsTesting: Bool { true }
}

public enum TestingSystem: String, CaseIterable, Sendable, Identifiable {
    case none
    case swiftTesting
    case xctest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "None"
        case .swiftTesting: "Swift Testing"
        case .xctest: "XCTest"
        }
    }

    public var unitTestFramework: String? {
        switch self {
        case .none: nil
        case .swiftTesting: "Testing"
        case .xctest: "XCTest"
        }
    }
}

public enum StorageStyle: String, CaseIterable, Sendable, Identifiable {
    case none
    case swiftData

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "None"
        case .swiftData: "SwiftData"
        }
    }
}

public enum DeviceFamily: String, CaseIterable, Sendable, Identifiable {
    case iPhone = "1"
    case iPad = "2"
    case universal = "1,2"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .universal: "iPhone and iPad"
        }
    }
}

public struct NewProjectConfiguration: Sendable {
    public var platform: NewProjectPlatform
    public var template: NewProjectTemplateKind
    public var name: String
    public var organizationIdentifier: String
    public var teamIdentifier: String?
    public var deviceFamily: DeviceFamily
    public var interface: NewProjectInterface
    public var testing: TestingSystem
    public var storage: StorageStyle
    public var location: URL
    public var createGitRepository: Bool

    public init(
        platform: NewProjectPlatform,
        template: NewProjectTemplateKind,
        name: String,
        organizationIdentifier: String,
        teamIdentifier: String?,
        deviceFamily: DeviceFamily,
        interface: NewProjectInterface = .swiftUI,
        testing: TestingSystem,
        storage: StorageStyle,
        location: URL,
        createGitRepository: Bool
    ) {
        self.platform = platform
        self.template = template
        self.name = name
        self.organizationIdentifier = organizationIdentifier
        self.teamIdentifier = teamIdentifier
        self.deviceFamily = deviceFamily
        self.interface = interface
        self.testing = testing
        self.storage = storage
        self.location = location
        self.createGitRepository = createGitRepository
    }

    public var bundleIdentifier: String {
        "\(organizationIdentifier).\(name)"
    }

    public var interfaceResolved: NewProjectInterface {
        NewProjectInterface.available(for: platform, template: template).contains(interface) ? interface : .swiftUI
    }

    public var storageResolved: StorageStyle {
        template.supportsStorage ? storage : .none
    }

    public var testingResolved: TestingSystem {
        template.supportsTesting ? testing : .none
    }
}
