import AppKit
import Observation

@MainActor
@Observable
final class ExternalOpener {
    static let shared = ExternalOpener()

    private(set) var version = 0
    private var pending: [URL] = []

    func accept(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pending.append(contentsOf: urls)
        version += 1
    }

    func take() -> [URL] {
        defer { pending.removeAll() }
        return pending
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    }

    func application(_ application: NSApplication, shouldSaveApplicationState coder: NSCoder) -> Bool {
        false
    }

    func application(_ application: NSApplication, shouldRestoreApplicationState coder: NSCoder) -> Bool {
        false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            ExternalOpener.shared.accept(urls)
        }
    }
}
