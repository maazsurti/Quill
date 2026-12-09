import AppKit
import CodeEditSourceEditor
import CodeEditTextView

@MainActor
final class DefinitionFlash: NSObject, TextViewCoordinator {
    private weak var controller: TextViewController?
    private var task: Task<Void, Never>?
    private var monitor: Any?
    private var pendingRange: NSRange?
    static let emphasisID = "quill.definitionFlash"
    private var id: String { Self.emphasisID }
    private var appliedAt: Date?
    private var expectedText: String?

    nonisolated func prepareCoordinator(controller: TextViewController) {
        MainActor.assumeIsolated {
            self.controller = controller
            applyFlash()
        }
    }

    nonisolated func controllerDidAppear(controller: TextViewController) {
        MainActor.assumeIsolated {
            applyFlash()
        }
    }

    nonisolated func textViewDidChangeText(controller: TextViewController) {
        MainActor.assumeIsolated {
            guard let appliedAt else { return }
            if let expectedText, controller.textView?.string == expectedText { return }
            guard Date().timeIntervalSince(appliedAt) > 0.25 else { return }
            cancel()
        }
    }

    nonisolated func destroy() {
        MainActor.assumeIsolated {
            cancel()
        }
    }

    func flash(range: NSRange, expectedText: String) {
        cancel()
        pendingRange = range
        self.expectedText = expectedText
        applyFlash()
        DispatchQueue.main.async { [weak self] in
            self?.applyFlash()
        }
    }

    private func applyFlash() {
        guard let range = pendingRange, range.length > 0, let textView = controller?.textView else { return }
        appliedAt = Date()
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
        appliedAt = nil
        expectedText = nil
        pendingRange = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        controller?.textView?.emphasisManager?.removeEmphases(for: id)
    }

    static func wordRange(in text: NSString, at offset: Int) -> NSRange {
        guard text.length > 0 else { return NSRange(location: 0, length: 0) }
        let start = min(max(offset, 0), text.length - 1)
        let wordCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        func isWord(_ index: Int) -> Bool {
            guard index >= 0, index < text.length,
                  let scalar = UnicodeScalar(text.character(at: index)) else { return false }
            return wordCharacters.contains(scalar)
        }
        guard isWord(start) else {
            return isWord(start - 1)
                ? NSRange(location: start - 1, length: 1)
                : NSRange(location: start, length: 1)
        }
        var lower = start
        while isWord(lower - 1) { lower -= 1 }
        var upper = start
        while isWord(upper + 1) { upper += 1 }
        return NSRange(location: lower, length: upper - lower + 1)
    }
}
