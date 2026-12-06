import AppKit

@MainActor
final class WorkspaceWindows {
    static let shared = WorkspaceWindows()

    private var entries: [String: WeakWindow] = [:]

    private struct WeakWindow {
        weak var window: NSWindow?
        weak var controller: WorkspaceController?
    }

    func register(_ url: URL, window: NSWindow, controller: WorkspaceController) {
        entries[key(for: url)] = WeakWindow(window: window, controller: controller)
    }

    func unregister(_ url: URL, window: NSWindow) {
        let urlKey = key(for: url)
        guard entries[urlKey]?.window === window else { return }
        entries.removeValue(forKey: urlKey)
    }

    func window(for url: URL) -> NSWindow? {
        entries[key(for: url)]?.window
    }

    func window(for controller: WorkspaceController) -> NSWindow? {
        entries.values.first { $0.controller === controller }?.window
    }

    func controller(for window: NSWindow) -> WorkspaceController? {
        entries.values.first { $0.window === window }?.controller
    }

    func key(for url: URL) -> String {
        let container = (try? ProjectLocator.locate(url))?.url ?? url
        return container.standardizedFileURL.path.lowercased()
    }
}
