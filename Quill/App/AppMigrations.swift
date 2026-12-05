import Foundation

enum AppMigrations {
    static func run() {
        migrateSidebarFontSize()
    }

    private static func migrateSidebarFontSize() {
        let defaults = UserDefaults.standard
        let legacyKey = "navigatorSize"
        guard defaults.object(forKey: NavigatorSize.storageKey) == nil,
              let legacy = defaults.string(forKey: legacyKey) else { return }
        let migrated: Double
        switch legacy {
        case "small": migrated = 12
        case "medium": migrated = 14
        case "large": migrated = 16
        default: migrated = NavigatorSize.defaultSize
        }
        defaults.set(migrated, forKey: NavigatorSize.storageKey)
        defaults.removeObject(forKey: legacyKey)
    }
}
