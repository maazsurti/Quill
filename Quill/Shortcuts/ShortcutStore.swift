import Observation
import SwiftUI

@MainActor
@Observable
final class ShortcutStore {
    private(set) var overrides: [ShortcutAction: ShortcutOverride] = [:]
    private(set) var revision = 0

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: ShortcutOverridesCodec.storageKey) {
            overrides = ShortcutOverridesCodec.decode(data)
        }
    }

    func combo(for action: ShortcutAction) -> ShortcutCombo? {
        ShortcutPolicy.effective(for: action, overrides: overrides)
    }

    func shortcut(for action: ShortcutAction) -> KeyboardShortcut? {
        combo(for: action)?.keyboardShortcut
    }

    func isCustomized(_ action: ShortcutAction) -> Bool {
        ShortcutPolicy.isCustomized(action, overrides: overrides)
    }

    func rejection(for combo: ShortcutCombo, action: ShortcutAction) -> ShortcutRejection? {
        ShortcutPolicy.rejection(for: combo, action: action, overrides: overrides)
    }

    func assign(_ combo: ShortcutCombo, to action: ShortcutAction) {
        overrides[action] = ShortcutOverride(combo: combo)
        persist()
    }

    func swap(_ action: ShortcutAction, with other: ShortcutAction) {
        let previous = ShortcutPolicy.effective(for: action, overrides: overrides)
        let incoming = ShortcutPolicy.effective(for: other, overrides: overrides)
        if let previous {
            overrides[other] = ShortcutOverride(combo: previous)
        } else {
            overrides[other] = .cleared
        }
        if let incoming {
            overrides[action] = ShortcutOverride(combo: incoming)
        } else {
            overrides[action] = .cleared
        }
        persist()
    }

    func clear(_ action: ShortcutAction) {
        overrides[action] = .cleared
        persist()
    }

    func reset(_ action: ShortcutAction) {
        overrides[action] = nil
        persist()
    }

    func restoreDefaults() {
        overrides = [:]
        persist()
    }

    private func persist() {
        revision += 1
        guard let data = ShortcutOverridesCodec.encode(overrides) else {
            defaults.removeObject(forKey: ShortcutOverridesCodec.storageKey)
            return
        }
        defaults.set(data, forKey: ShortcutOverridesCodec.storageKey)
    }
}
