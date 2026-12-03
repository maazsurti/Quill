import AppKit
import Darwin
import Observation
import SwiftTerm

@MainActor
@Observable
final class TerminalSession {
    private(set) var hasExited = false
    private(set) var exitCode: Int32?
    private(set) var isRunning = false

    private var launch: TerminalLaunch?
    private var needsFocus = false
    private var isTerminated = false
    private var terminalView: TerminalDisplay?

    var view: TerminalDisplay {
        if let terminalView {
            return terminalView
        }
        let created = TerminalDisplay(frame: NSRect(x: 0, y: 0, width: 640, height: 240))
        created.processDelegate = self
        created.setAccessibilityIdentifier("quill.terminal.view")
        terminalView = created
        return created
    }

    var shellProcessID: pid_t {
        hasExited ? 0 : (terminalView?.process?.shellPid ?? 0)
    }

    func start(in directory: URL) {
        guard launch == nil else { return }
        launch = TerminalLaunch(workingDirectory: directory)
        runShell()
    }

    func restart() {
        guard hasExited, !isTerminated, launch != nil else { return }
        runShell()
    }

    func requestFocus() {
        needsFocus = true
        focusIfNeeded()
    }

    func focusIfNeeded(attempt: Int = 0) {
        guard needsFocus, let terminalView else { return }
        guard let window = terminalView.window else {
            guard attempt < 20 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.focusIfNeeded(attempt: attempt + 1)
            }
            return
        }
        needsFocus = false
        window.makeFirstResponder(terminalView)
    }

    func terminate() {
        guard !isTerminated else { return }
        isTerminated = true
        let pid = shellProcessID
        guard pid > 0 else { return }
        kill(-pid, SIGHUP)
        terminalView?.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            if kill(pid, 0) == 0 {
                kill(-pid, SIGKILL)
            }
        }
    }

    private func runShell() {
        guard let launch, !isTerminated else { return }
        hasExited = false
        exitCode = nil
        let view = self.view
        view.startProcess(
            executable: launch.executable,
            args: launch.arguments,
            environment: launch.environment,
            currentDirectory: launch.workingDirectory
        )
        isRunning = true
        requestFocus()
    }
}

extension TerminalSession: LocalProcessTerminalViewDelegate {
    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor in
            self.shellExited(code: exitCode)
        }
    }

    private func shellExited(code: Int32?) {
        isRunning = false
        exitCode = code.map(Self.normalizedExitCode)
        hasExited = !isTerminated
    }

    private static func normalizedExitCode(_ status: Int32) -> Int32 {
        status & 0x7F == 0 ? (status >> 8) & 0xFF : status
    }
}
