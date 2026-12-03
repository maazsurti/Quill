import AppKit

enum AppIconStyle: String, CaseIterable, Identifiable {
    case rose
    case amber
    case ice
    case emerald
    case violet

    static let storageKey = "appIcon"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rose: "Rose"
        case .amber: "Amber"
        case .ice: "Ice"
        case .emerald: "Emerald"
        case .violet: "Violet"
        }
    }

    var assetName: String {
        switch self {
        case .rose: "AppIcon"
        case .amber: "AppIconAmber"
        case .ice: "AppIconIce"
        case .emerald: "AppIconEmerald"
        case .violet: "AppIconViolet"
        }
    }

    var image: NSImage? {
        NSImage(named: assetName)
    }

    static var stored: AppIconStyle {
        UserDefaults.standard.string(forKey: storageKey).flatMap(AppIconStyle.init(rawValue:)) ?? .rose
    }

    @MainActor
    func apply() {
        NSApp.applicationIconImage = self == .rose ? nil : image
    }
}