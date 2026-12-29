import AppKit

@MainActor
final class WindowActions {
    static let shared = WindowActions()

    var open: ((URL) -> Void)?
    var welcome: (() -> Void)?
    var dismissWelcome: (() -> Void)?
    var simulators: (() -> Void)?
}

@MainActor
final class ExternalOpener {
    static let shared = ExternalOpener()

    private var pending: [URL] = []
    private var handedOffControllers: [URL: WorkspaceController] = [:]
    private var launchPhase = true
    private var openedDuringLaunch = false
    private var wantsWelcome = false
    private var wantsDismissWelcome = false

    func accept(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pending.append(contentsOf: urls)
        flush()
    }

    func open(_ url: URL, reusing controller: WorkspaceController) {
        if WorkspaceWindows.shared.window(for: url) == nil {
            handedOffControllers[url.standardizedFileURL] = controller
        }
        open(url)
    }

    func takeController(for url: URL) -> WorkspaceController? {
        handedOffControllers.removeValue(forKey: url.standardizedFileURL)
    }

    func open(_ url: URL) {
        if launchPhase {
            openedDuringLaunch = true
        }
        if let window = WorkspaceWindows.shared.window(for: url) {
            dismissWelcome()
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard let action = WindowActions.shared.open else {
            pending.append(url)
            return
        }
        action(url)
        dismissWelcome()
    }

    func finishLaunch() {
        launchPhase = false
        openedDuringLaunch = false
    }

    func showWelcome() {
        guard !(launchPhase && openedDuringLaunch) else { return }
        guard NSApp.windows.allSatisfy({ $0.title != "Welcome" || !$0.isVisible }) else { return }
        guard let action = WindowActions.shared.welcome else {
            wantsWelcome = true
            return
        }
        action()
    }

    func dismissWelcome() {
        guard let action = WindowActions.shared.dismissWelcome else {
            wantsDismissWelcome = true
            return
        }
        action()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard NSApp.windows.contains(where: { $0.identifier?.rawValue == "welcome" && $0.isVisible })
            else { return }
            action()
        }
    }

    func flush() {
        if wantsDismissWelcome, let action = WindowActions.shared.dismissWelcome {
            wantsDismissWelcome = false
            action()
        }
        if wantsWelcome, let action = WindowActions.shared.welcome {
            wantsWelcome = false
            action()
        }
        guard WindowActions.shared.open != nil, !pending.isEmpty else { return }
        let urls = pending
        pending.removeAll()
        for url in urls {
            open(url)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    nonisolated(unsafe) static var launchOpensDocument = false

    private var launchURLs: [URL] = []
    private var didFinishLaunching = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppAppearance.stored.apply()
        NSWindow.allowsAutomaticWindowTabbing = false
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        HighlightWarmup.start()
    }

    func application(_ application: NSApplication, shouldSaveApplicationState coder: NSCoder) -> Bool {
        false
    }

    func application(_ application: NSApplication, shouldRestoreApplicationState coder: NSCoder) -> Bool {
        false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            if didFinishLaunching {
                ExternalOpener.shared.accept(urls)
            } else {
                AppDelegate.launchOpensDocument = true
                launchURLs.append(contentsOf: urls)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIconStyle.stored.apply()
        didFinishLaunching = true
#if QUILL_AUTOMATION
        MainActor.assumeIsolated {
            AutomationServer.shared.start()
        }
#endif
        let urls = launchURLs
        let handlesOpen = AppDelegate.launchOpensDocument
        launchURLs.removeAll()
        Task { @MainActor in
            if !urls.isEmpty {
                ExternalOpener.shared.accept(urls)
            } else if !handlesOpen {
                ExternalOpener.shared.showWelcome()
            }
            ExternalOpener.shared.finishLaunch()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            WorkspaceController.terminateLiveRuns()
            ProcessHandle.terminateAllRunning()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Task { @MainActor in
                ExternalOpener.shared.showWelcome()
            }
        }
        return true
    }
}
