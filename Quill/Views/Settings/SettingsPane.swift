import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case appearance
    case editor
    case sourceControl
    case keyboardShortcuts

    static let storageKey = "settingsPane"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .editor: "Editor"
        case .sourceControl: "Source Control"
        case .keyboardShortcuts: "Keyboard Shortcuts"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintbrush.fill"
        case .editor: "textformat.size"
        case .sourceControl: "arrow.triangle.branch"
        case .keyboardShortcuts: "keyboard.fill"
        }
    }

    var color: Color {
        switch self {
        case .appearance: Color(nsColor: .systemPurple)
        case .editor: Color(nsColor: .systemBlue)
        case .sourceControl: Color(nsColor: .systemOrange)
        case .keyboardShortcuts: Color(nsColor: .systemGray)
        }
    }

    var keywords: [String] {
        switch self {
        case .appearance: ["icon", "app icon", "dock", "colour", "color"]
        case .editor: ["font", "size", "text", "terminal", "zoom"]
        case .sourceControl: ["git", "diff", "changes", "split", "unified"]
        case .keyboardShortcuts: ["keys", "shortcut", "hotkey", "keybinding"]
        }
    }

    func matches(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        return title.localizedCaseInsensitiveContains(trimmed)
            || keywords.contains { $0.localizedCaseInsensitiveContains(trimmed) }
    }
}

