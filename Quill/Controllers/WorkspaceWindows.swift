import AppKit

@MainActor
final class WorkspaceWindows {
    static let shared = WorkspaceWindows()

    private var entries: [String: WeakWindow] = [:]

    private struct WeakWindow {
        weak var window: NSWindow?
    }

    func register(_ url: URL, window: NSWindow) {
        entries[key(for: url)] = WeakWindow(window: window)
    }

    func unregister(_ url: URL) {
        entries.removeValue(forKey: key(for: url))
    }

    func window(for url: URL) -> NSWindow? {
        guard let window = entries[key(for: url)]?.window else { return nil }
        return window
    }

    var hasVisibleWindow: Bool {
        entries.values.contains { $0.window?.isVisible == true }
    }

    func key(for url: URL) -> String {
        let container = (try? ProjectLocator.locate(url))?.url ?? url
        return container.standardizedFileURL.path.lowercased()
    }
}
