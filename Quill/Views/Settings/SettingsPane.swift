import AppKit
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case appearance
    case editor
    case sourceControl
    case keyboardShortcuts
    case acknowledgements

    static let storageKey = "settingsPane"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .editor: "Editor"
        case .sourceControl: "Source Control"
        case .keyboardShortcuts: "Keyboard Shortcuts"
        case .acknowledgements: "Acknowledgements"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintbrush.fill"
        case .editor: "textformat.size"
        case .sourceControl: "arrow.triangle.branch"
        case .keyboardShortcuts: "keyboard.fill"
        case .acknowledgements: "heart.text.square"
        }
    }

    var color: Color {
        switch self {
        case .appearance: Color(nsColor: .systemPurple)
        case .editor: Color(nsColor: .systemBlue)
        case .sourceControl: Color(nsColor: .systemOrange)
        case .keyboardShortcuts: Color(nsColor: .systemGray)
        case .acknowledgements: Color(nsColor: .systemPink)
        }
    }

    var keywords: [String] {
        switch self {
        case .appearance: ["icon", "app icon", "dock", "colour", "color"]
        case .editor: ["font", "size", "text", "terminal", "zoom"]
        case .sourceControl: ["git", "diff", "changes", "split", "unified"]
        case .keyboardShortcuts: ["keys", "shortcut", "hotkey", "keybinding"]
        case .acknowledgements: ["credits", "licences", "licenses", "open source", "thanks"]
        }
    }

    func matches(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        return title.localizedCaseInsensitiveContains(trimmed)
            || keywords.contains { $0.localizedCaseInsensitiveContains(trimmed) }
    }
}

@MainActor
enum SettingsNavigation {
    static func open(_ pane: SettingsPane) {
        UserDefaults.standard.set(pane.rawValue, forKey: SettingsPane.storageKey)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }
}
