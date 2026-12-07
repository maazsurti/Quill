import AppKit
import CodeEditSourceEditor
import CodeEditTextView

@MainActor
final class DefinitionFlash: NSObject, TextViewCoordinator {
    private weak var controller: TextViewController?
    private var task: Task<Void, Never>?
    private var monitor: Any?
    private var pendingRange: NSRange?
    private let id = "quill.definitionFlash"

    nonisolated func prepareCoordinator(controller: TextViewController) {
        MainActor.assumeIsolated {
            self.controller = controller
            self.applyFlash()
        }
    }

    nonisolated func controllerDidAppear(controller: TextViewController) {
        MainActor.assumeIsolated {
            self.applyFlash()
        }
    }

    nonisolated func textViewDidChangeText(controller: TextViewController) {
        MainActor.assumeIsolated {
            cancel()
        }
    }

    nonisolated func destroy() {
        MainActor.assumeIsolated {
            cancel()
        }
    }

    func flash(range: NSRange) {
        cancel()
        pendingRange = range
        applyFlash()
    }

    private func applyFlash() {
        guard let range = pendingRange, range.length > 0, let textView = controller?.textView else { return }
        pendingRange = nil
        textView.layoutManager.layoutLines()
        textView.scrollToRange(range, always: true, headroomLines: 3)
        textView.emphasisManager?.addEmphasis(
            Emphasis(
                range: range,
                style: .highlight(color: NSColor.controlAccentColor.withAlphaComponent(0.25), cornerRadius: 4)
            ),
            for: id
        )
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.cancel()
            }
            return event
        }
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.cancel()
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        pendingRange = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        controller?.textView?.emphasisManager?.removeEmphases(for: id)
    }
}
