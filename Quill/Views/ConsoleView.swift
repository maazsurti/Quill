import AppKit
import SwiftUI

struct ConsoleView: View {
    let controller: WorkspaceController
    @Binding var autoScroll: Bool
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        ConsoleTextViewRepresentable(
            lines: controller.logLines,
            fontSize: 11 * chrome.scale,
            autoScroll: $autoScroll
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(alignment: .topLeading) {
            if controller.logLines.isEmpty {
                Text("No Output")
                    .font(chrome.font(11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct ConsoleTextViewRepresentable: NSViewRepresentable {
    let lines: [LogLine]
    let fontSize: CGFloat
    @Binding var autoScroll: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(autoScroll: $autoScroll)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.borderType = .noBorder

        let contentSize = scrollView.contentSize
        let textView = ConsoleNSView(frame: NSRect(origin: .zero, size: contentSize))
        textView.isEditable = false
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 14, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.setAccessibilityIdentifier("console.textView")

        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true
        context.coordinator.attach(scrollView: scrollView, textView: textView)
        context.coordinator.update(lines: lines, fontSize: fontSize, autoScroll: autoScroll)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.autoScrollBinding = $autoScroll
        context.coordinator.update(lines: lines, fontSize: fontSize, autoScroll: autoScroll)
    }

    @MainActor
    final class Coordinator: NSObject {
        var autoScrollBinding: Binding<Bool>
        private weak var scrollView: NSScrollView?
        private weak var textView: ConsoleNSView?
        nonisolated(unsafe) private var boundsObserver: NSObjectProtocol?
        private var renderedCount = 0
        private var firstLineID: UUID?
        private var lastFontSize: CGFloat = 0
        private var lastAutoScroll = true
        private var isProgrammaticScroll = false

        init(autoScroll: Binding<Bool>) {
            self.autoScrollBinding = autoScroll
            self.lastAutoScroll = autoScroll.wrappedValue
        }

        deinit {
            if let boundsObserver {
                NotificationCenter.default.removeObserver(boundsObserver)
            }
        }

        func attach(scrollView: NSScrollView, textView: ConsoleNSView) {
            self.scrollView = scrollView
            self.textView = textView
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScrollChange()
                }
            }
        }

        func update(lines: [LogLine], fontSize: CGFloat, autoScroll: Bool) {
            guard let textView, let storage = textView.textStorage else { return }
            let autoScrollTurnedOn = autoScroll && !lastAutoScroll
            lastAutoScroll = autoScroll

            var appended = false
            if lines.isEmpty {
                if renderedCount > 0 || storage.length > 0 {
                    storage.beginEditing()
                    storage.setAttributedString(NSAttributedString())
                    storage.endEditing()
                    textView.highlights = []
                    renderedCount = 0
                    firstLineID = nil
                }
                lastFontSize = fontSize
                return
            }

            let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            let canAppend = lines.first?.id == firstLineID
                && lines.count >= renderedCount
                && abs(fontSize - lastFontSize) < 0.01

            if canAppend {
                if lines.count > renderedCount {
                    storage.beginEditing()
                    var location = storage.length
                    for index in renderedCount..<lines.count {
                        let line = lines[index]
                        let isFirst = index == 0
                        let attributed = Self.format(line: line, font: font, prependNewline: !isFirst)
                        let rangeStart = isFirst ? location : location + 1
                        let lineLength = attributed.length - (isFirst ? 0 : 1)
                        storage.append(attributed)
                        if let highlight = Self.highlight(for: line, range: NSRange(location: rangeStart, length: max(1, lineLength))) {
                            textView.highlights.append(highlight)
                        }
                        location += attributed.length
                    }
                    storage.endEditing()
                    renderedCount = lines.count
                    appended = true
                    textView.needsDisplay = true
                }
            } else {
                let buffer = NSMutableAttributedString()
                var highlights: [ConsoleNSView.LineHighlight] = []
                for (index, line) in lines.enumerated() {
                    let isFirst = index == 0
                    let attributed = Self.format(line: line, font: font, prependNewline: !isFirst)
                    let rangeStart = isFirst ? buffer.length : buffer.length + 1
                    let lineLength = attributed.length - (isFirst ? 0 : 1)
                    buffer.append(attributed)
                    if let highlight = Self.highlight(for: line, range: NSRange(location: rangeStart, length: max(1, lineLength))) {
                        highlights.append(highlight)
                    }
                }
                storage.beginEditing()
                storage.setAttributedString(buffer)
                storage.endEditing()
                textView.highlights = highlights
                firstLineID = lines.first?.id
                renderedCount = lines.count
                lastFontSize = fontSize
                appended = true
                textView.needsDisplay = true
            }

            if autoScroll && (appended || autoScrollTurnedOn) {
                scrollToBottom()
            }
        }

        private func scrollToBottom() {
            guard let textView else { return }
            isProgrammaticScroll = true
            textView.layoutManager?.ensureLayout(for: textView.textContainer!)
            textView.scrollToEndOfDocument(nil)
            isProgrammaticScroll = false
        }

        private func handleScrollChange() {
            guard !isProgrammaticScroll, let scrollView, let documentView = scrollView.documentView else { return }
            let clipBounds = scrollView.contentView.bounds
            let docHeight = documentView.bounds.height
            let distanceFromBottom = docHeight - clipBounds.maxY
            let atBottom = distanceFromBottom <= 4
            if autoScrollBinding.wrappedValue != atBottom {
                autoScrollBinding.wrappedValue = atBottom
                lastAutoScroll = atBottom
            }
        }

        private static func format(line: LogLine, font: NSFont, prependNewline: Bool) -> NSAttributedString {
            let result = NSMutableAttributedString()
            if prependNewline {
                result.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 2
            let metaAttributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.tertiaryLabelColor,
                .paragraphStyle: paragraph
            ]
            if let time = line.time {
                result.append(NSAttributedString(string: "\(time) ", attributes: metaAttributes))
            }
            if let category = line.category {
                result.append(NSAttributedString(string: "[\(category)] ", attributes: metaAttributes))
            }
            let textColor: NSColor
            if line.source == .system || line.level == .debug {
                textColor = .secondaryLabelColor
            } else {
                textColor = .labelColor
            }
            result.append(NSAttributedString(
                string: line.message ?? line.text,
                attributes: [
                    .font: font,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraph
                ]
            ))
            return result
        }

        private static func highlight(for line: LogLine, range: NSRange) -> ConsoleNSView.LineHighlight? {
            guard line.source != .system else { return nil }
            switch line.level {
            case .error:
                return ConsoleNSView.LineHighlight(
                    range: range,
                    fill: NSColor.systemYellow.withAlphaComponent(0.14),
                    bar: .systemYellow
                )
            case .warning:
                return ConsoleNSView.LineHighlight(
                    range: range,
                    fill: NSColor.systemOrange.withAlphaComponent(0.14),
                    bar: .systemOrange
                )
            case .fault:
                return ConsoleNSView.LineHighlight(
                    range: range,
                    fill: NSColor.systemRed.withAlphaComponent(0.14),
                    bar: .systemRed
                )
            case .default, .info, .debug:
                return nil
            }
        }
    }
}

final class ConsoleNSView: NSTextView {
    struct LineHighlight {
        let range: NSRange
        let fill: NSColor
        let bar: NSColor
    }

    var highlights: [LineHighlight] = []

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard !highlights.isEmpty, let layoutManager, let textContainer else { return }
        let origin = textContainerOrigin
        let totalLength = textStorage?.length ?? 0
        guard totalLength > 0 else { return }

        for highlight in highlights {
            guard highlight.range.location < totalLength else { continue }
            let clampedLength = min(highlight.range.length, totalLength - highlight.range.location)
            let clamped = NSRange(location: highlight.range.location, length: max(1, clampedLength))
            let glyphRange = layoutManager.glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
            var lineRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            lineRect.origin.y += origin.y
            lineRect.origin.x = 6
            lineRect.size.width = max(0, bounds.width - 12)
            guard lineRect.intersects(rect) else { continue }
            highlight.fill.setFill()
            lineRect.fill()
            highlight.bar.setFill()
            NSRect(x: 6, y: lineRect.minY, width: 2, height: lineRect.height).fill()
        }
    }
}
