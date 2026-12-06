import AppKit
import CodeEditTextView
import Rearrange

@MainActor
public final class SnippetPlaceholderSession {
    public struct Placeholder: Equatable {
        public var range: NSRange
        public var index: Int
        public var value: String

        public init(range: NSRange, index: Int, value: String) {
            self.range = range
            self.index = index
            self.value = value
        }
    }

    private static let emphasisGroup = "quill.snippet.placeholders"
    private static let tabKeyCode: UInt16 = 48
    private static let returnKeyCode: UInt16 = 36
    private static let enterKeyCode: UInt16 = 76
    private static let escapeKeyCode: UInt16 = 53

    public private(set) var placeholders: [Placeholder] = []
    private var activeIndex = -1
    private weak var textView: TextView?
    private var emphasisUpdateScheduled = false

    public var isActive: Bool { !placeholders.isEmpty }

    public init() {}

    public func begin(textView: TextView, placeholders: [Placeholder]) {
        end()
        guard !placeholders.isEmpty else { return }
        SuggestionController.shared.close()
        self.textView = textView
        self.placeholders = placeholders.sorted { lhs, rhs in
            lhs.index == rhs.index ? lhs.range.location < rhs.range.location : lhs.index < rhs.index
        }
        activeIndex = 0
        selectActive()
        applyEmphases()
    }

    public func end() {
        textView?.emphasisManager?.removeEmphases(for: Self.emphasisGroup)
        placeholders = []
        activeIndex = -1
        textView = nil
    }

    public func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard isActive, event.type == .keyDown, textView?.window?.firstResponder === textView else {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case Self.tabKeyCode:
            advance(by: flags.contains(.shift) ? -1 : 1)
            return true
        case Self.returnKeyCode, Self.enterKeyCode:
            expandActive()
            advance(by: 1)
            return true
        case Self.escapeKeyCode:
            end()
            return true
        default:
            return false
        }
    }

    public func didReplaceCharacters(in range: NSRange, with string: String) {
        guard isActive else { return }
        let insertedLength = (string as NSString).length
        let delta = insertedLength - range.length
        let editStart = range.location
        let editEnd = NSMaxRange(range)
        var updated: [Placeholder] = []
        var touched = false

        for placeholder in placeholders {
            let start = placeholder.range.location
            let end = NSMaxRange(placeholder.range)
            var next = placeholder
            if editEnd <= start {
                next.range.location += delta
            } else if editStart >= end {
                if editStart == end && insertedLength > 0 {
                    touched = true
                }
            } else if editStart <= start && editEnd >= end {
                touched = true
                continue
            } else if editStart >= start && editEnd <= end {
                touched = true
                next.range.length = max(0, end + delta - start)
            } else {
                touched = true
                let newStart = min(start, editStart)
                let newEnd = max(end + delta, editStart + insertedLength)
                next.range = NSRange(location: newStart, length: max(0, newEnd - newStart))
            }
            updated.append(next)
        }

        placeholders = updated

        guard !placeholders.isEmpty else {
            end()
            return
        }

        if !touched {
            end()
            return
        }

        if activeIndex >= placeholders.count || !placeholders.indices.contains(activeIndex) {
            activeIndex = -1
        }
        scheduleEmphasisUpdate()
    }

    private func expandActive() {
        guard let textView, placeholders.indices.contains(activeIndex) else { return }
        let placeholder = placeholders[activeIndex]
        guard !placeholder.value.isEmpty else { return }
        let length = (placeholder.value as NSString).length
        guard placeholder.range.length != length,
              NSMaxRange(placeholder.range) <= textView.string.utf16.count else { return }
        textView.replaceCharacters(in: placeholder.range, with: placeholder.value)
    }

    private func advance(by delta: Int) {
        guard let textView,
              let caret = textView.selectionManager.textSelections.first?.range else {
            finish()
            return
        }
        let next: Int?
        if delta > 0 {
            next = placeholders.indices.first { offset in
                let range = placeholders[offset].range
                return range.location >= NSMaxRange(caret) && range != caret
            }
        } else {
            next = placeholders.indices.last { offset in
                let range = placeholders[offset].range
                return NSMaxRange(range) <= caret.location && range != caret
            }
        }
        guard let next else {
            finish()
            return
        }
        activeIndex = next
        selectActive()
        applyEmphases()
    }

    private func finish() {
        if let textView, let caret = textView.selectionManager.textSelections.first?.range,
           let placeholder = placeholders.first(where: { $0.range == caret }) {
            let position = min(NSMaxRange(placeholder.range), textView.string.utf16.count)
            textView.selectionManager.setSelectedRange(NSRange(location: position, length: 0))
        }
        end()
    }

    private func selectActive() {
        guard let textView, placeholders.indices.contains(activeIndex) else { return }
        let range = placeholders[activeIndex].range
        guard NSMaxRange(range) <= textView.string.utf16.count else { return }
        textView.selectionManager.setSelectedRange(range)
        textView.scrollSelectionToVisible()
    }

    private func scheduleEmphasisUpdate() {
        textView?.emphasisManager?.removeEmphases(for: Self.emphasisGroup)
        guard !emphasisUpdateScheduled else { return }
        emphasisUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.emphasisUpdateScheduled = false
            self?.applyEmphases()
        }
    }

    private func applyEmphases() {
        guard let textView, let manager = textView.emphasisManager, !placeholders.isEmpty else { return }
        let textLength = textView.string.utf16.count
        let color = NSColor.controlAccentColor
        let emphases = placeholders.enumerated().compactMap { offset, placeholder -> Emphasis? in
            guard placeholder.range.location >= 0, NSMaxRange(placeholder.range) <= textLength else { return nil }
            let active = offset == activeIndex
            let fill = color.withAlphaComponent(active ? 0.28 : 0.14)
            return Emphasis(range: placeholder.range, style: .outline(color: fill, fill: true), inactive: true)
        }
        manager.replaceEmphases(emphases, for: Self.emphasisGroup)
        manager.updateLayerBackgrounds()
    }
}
