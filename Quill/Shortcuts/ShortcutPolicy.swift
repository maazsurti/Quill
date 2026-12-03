import Foundation

struct ShortcutOverride: Codable, Hashable, Sendable {
    let key: String?
    let modifiers: ShortcutModifiers

    init(key: String?, modifiers: ShortcutModifiers) {
        self.key = key
        self.modifiers = modifiers
    }

    init(combo: ShortcutCombo) {
        self.key = combo.key
        self.modifiers = combo.modifiers
    }

    static let cleared = ShortcutOverride(key: nil, modifiers: [])

    var combo: ShortcutCombo? {
        guard let key, !key.isEmpty else { return nil }
        return ShortcutCombo(key: key, modifiers: modifiers)
    }
}

enum ShortcutRejection: Equatable, Sendable {
    case needsModifier
    case reserved
    case unsupported
    case conflict(ShortcutAction)
}

enum ShortcutPolicy {
    static let reserved: [ShortcutCombo] = [
        ShortcutCombo(key: "q", modifiers: [.command]),
        ShortcutCombo(key: "h", modifiers: [.command]),
        ShortcutCombo(key: "h", modifiers: [.command, .option]),
        ShortcutCombo(key: "m", modifiers: [.command]),
        ShortcutCombo(key: ",", modifiers: [.command]),
        ShortcutCombo(key: "`", modifiers: [.command]),
        ShortcutCombo(key: "c", modifiers: [.command]),
        ShortcutCombo(key: "v", modifiers: [.command]),
        ShortcutCombo(key: "x", modifiers: [.command]),
        ShortcutCombo(key: "a", modifiers: [.command]),
        ShortcutCombo(key: "z", modifiers: [.command]),
        ShortcutCombo(key: "z", modifiers: [.command, .shift]),
        ShortcutCombo(key: "f", modifiers: [.command]),
        ShortcutCombo(key: "g", modifiers: [.command]),
        ShortcutCombo(key: "g", modifiers: [.command, .shift]),
        ShortcutCombo(key: "f", modifiers: [.command, .option]),
    ]

    static func effective(
        for action: ShortcutAction,
        overrides: [ShortcutAction: ShortcutOverride]
    ) -> ShortcutCombo? {
        if let override = overrides[action] {
            return override.combo
        }
        return action.defaultShortcut
    }

    static func isCustomized(
        _ action: ShortcutAction,
        overrides: [ShortcutAction: ShortcutOverride]
    ) -> Bool {
        guard let override = overrides[action] else { return false }
        return override.combo != action.defaultShortcut
    }

    static func rejection(
        for combo: ShortcutCombo,
        action: ShortcutAction,
        overrides: [ShortcutAction: ShortcutOverride]
    ) -> ShortcutRejection? {
        if !combo.isFunctionKey && !combo.hasCommandOrControl {
            return .needsModifier
        }
        if combo.keyboardShortcut == nil {
            return .unsupported
        }
        if reserved.contains(combo) {
            return .reserved
        }
        if let other = conflictingAction(for: combo, action: action, overrides: overrides) {
            return .conflict(other)
        }
        return nil
    }

    static func conflictingAction(
        for combo: ShortcutCombo,
        action: ShortcutAction,
        overrides: [ShortcutAction: ShortcutOverride]
    ) -> ShortcutAction? {
        for other in ShortcutAction.allCases where other != action {
            if effective(for: other, overrides: overrides) == combo {
                return other
            }
        }
        return nil
    }
}

enum ShortcutOverridesCodec {
    static let storageKey = "Quill.shortcuts"
    static let clearedKey = "none"

    static func encode(_ overrides: [ShortcutAction: ShortcutOverride]) -> Data? {
        var stored: [String: ShortcutOverride] = [:]
        for (action, override) in overrides where override.combo != action.defaultShortcut {
            stored[action.rawValue] = override
        }
        return try? JSONEncoder().encode(stored)
    }

    static func decode(_ data: Data) -> [ShortcutAction: ShortcutOverride] {
        guard let stored = try? JSONDecoder().decode([String: ShortcutOverride].self, from: data) else {
            return [:]
        }
        var result: [ShortcutAction: ShortcutOverride] = [:]
        for (rawValue, override) in stored {
            guard let action = ShortcutAction(rawValue: rawValue) else { continue }
            guard override.key == nil || override.combo != nil else { continue }
            guard override.combo != action.defaultShortcut else { continue }
            result[action] = override
        }
        return result
    }
}

enum EditorFontSize {
    static let minimum = 9.0
    static let maximum = 28.0
    static let step = 1.0
    static let defaultEditor = 13.0
    static let defaultTerminal = 11.0

    static func clamp(_ size: Double) -> Double {
        min(max(size, minimum), maximum)
    }

    static func bigger(_ size: Double) -> Double {
        clamp(size + step)
    }

    static func smaller(_ size: Double) -> Double {
        clamp(size - step)
    }
}
