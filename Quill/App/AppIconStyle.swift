import AppKit
import SwiftUI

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

    var tint: Color {
        switch self {
        case .rose: Color(red: 0.886, green: 0.243, blue: 0.455)
        case .amber: Color(red: 0.941, green: 0.478, blue: 0.122)
        case .ice: Color(red: 0.184, green: 0.553, blue: 0.878)
        case .emerald: Color(red: 0.078, green: 0.659, blue: 0.400)
        case .violet: Color(red: 0.541, green: 0.302, blue: 0.941)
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