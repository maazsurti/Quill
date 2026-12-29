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
                    textView.entryRanges = []
                    textView.pillHighlights = []
                    renderedCount = 0
                    firstLineID = nil
                }
                lastFontSize = fontSize
                return
            }

            let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            let mediumFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)
            let metaFont = NSFont.monospacedSystemFont(ofSize: max(9, fontSize - 0.5), weight: .regular)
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
                        let formatted = Self.format(
                            line: line,
                            font: font,
                            mediumFont: mediumFont,
                            metaFont: metaFont,
                            prependNewline: !isFirst,
                            baseLocation: location
                        )
                        let rangeStart = isFirst ? location : location + 1
                        let lineLength = formatted.attributed.length - (isFirst ? 0 : 1)
                        let entryRange = NSRange(location: rangeStart, length: max(1, lineLength))
                        storage.append(formatted.attributed)
                        textView.entryRanges.append(entryRange)
                        textView.pillHighlights.append(contentsOf: formatted.pills)
                        if let highlight = Self.highlight(for: line, range: entryRange) {
                            textView.highlights.append(highlight)
                        }
                        location += formatted.attributed.length
                    }
                    storage.endEditing()
                    renderedCount = lines.count
                    appended = true
                    textView.needsDisplay = true
                }
            } else {
                let buffer = NSMutableAttributedString()
                var highlights: [ConsoleNSView.LineHighlight] = []
                var entryRanges: [NSRange] = []
                var pills: [ConsoleNSView.PillHighlight] = []
                for (index, line) in lines.enumerated() {
                    let isFirst = index == 0
                    let formatted = Self.format(
                        line: line,
                        font: font,
                        mediumFont: mediumFont,
                        metaFont: metaFont,
                        prependNewline: !isFirst,
                        baseLocation: buffer.length
                    )
                    let rangeStart = isFirst ? buffer.length : buffer.length + 1
                    let lineLength = formatted.attributed.length - (isFirst ? 0 : 1)
                    let entryRange = NSRange(location: rangeStart, length: max(1, lineLength))
                    buffer.append(formatted.attributed)
                    entryRanges.append(entryRange)
                    pills.append(contentsOf: formatted.pills)
                    if let highlight = Self.highlight(for: line, range: entryRange) {
                        highlights.append(highlight)
                    }
                }
                storage.beginEditing()
                storage.setAttributedString(buffer)
                storage.endEditing()
                textView.highlights = highlights
                textView.entryRanges = entryRanges
                textView.pillHighlights = pills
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

        private struct FormattedLine {
            let attributed: NSAttributedString
            let pills: [ConsoleNSView.PillHighlight]
        }

        private static let tagPalette: [NSColor] = [
            .systemTeal,
            .systemBlue,
            .systemIndigo,
            .systemPurple,
            .systemMint,
            .systemCyan,
            .systemPink
        ]

        private static func tagColor(for tag: String, isNoise: Bool) -> NSColor {
            if isNoise {
                return .secondaryLabelColor
            }
            switch tag.trimmingCharacters(in: .whitespaces).lowercased() {
            case "fault", "fatal", "critical", "error", "err":
                return .systemRed
            case "warn", "warning":
                return .systemOrange
            default:
                var hash: UInt64 = 5381
                for byte in tag.lowercased().utf8 {
                    hash = ((hash << 5) &+ hash) &+ UInt64(byte)
                }
                return tagPalette[Int(hash % UInt64(tagPalette.count))]
            }
        }

        private static let paragraphSpacing: CGFloat = 6

        private static func format(
            line: LogLine,
            font: NSFont,
            mediumFont: NSFont,
            metaFont: NSFont,
            prependNewline: Bool,
            baseLocation: Int
        ) -> FormattedLine {
            let result = NSMutableAttributedString()
            var pills: [ConsoleNSView.PillHighlight] = []
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = ConsoleNSView.lineSpacing
            paragraph.paragraphSpacing = paragraphSpacing
            paragraph.headIndent = 12

            if prependNewline {
                result.append(NSAttributedString(string: "\n", attributes: [
                    .font: font,
                    .paragraphStyle: paragraph
                ]))
            }

            if let time = line.time {
                result.append(NSAttributedString(string: "\(time) ", attributes: [
                    .font: metaFont,
                    .foregroundColor: NSColor.tertiaryLabelColor,
                    .paragraphStyle: paragraph
                ]))
            }

            for tag in line.tags {
                let color = tagColor(for: tag, isNoise: line.isNoise)
                let label = line.isNoise ? " \(tag) " : "[\(tag)]"
                let start = baseLocation + result.length
                let textColor = line.isNoise ? NSColor.tertiaryLabelColor : color
                let pillFill = line.isNoise
                    ? NSColor.labelColor.withAlphaComponent(0.06)
                    : color.withAlphaComponent(0.14)
                result.append(NSAttributedString(string: label, attributes: [
                    .font: line.isNoise ? metaFont : mediumFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraph
                ]))
                let pillRange = NSRange(location: start, length: label.utf16.count)
                pills.append(ConsoleNSView.PillHighlight(range: pillRange, fill: pillFill))
                result.append(NSAttributedString(string: " ", attributes: [
                    .font: font,
                    .paragraphStyle: paragraph
                ]))
            }

            let isMuted = line.source == .system || line.level == .debug || line.isNoise
            let bodyColor: NSColor
            if line.isNoise {
                bodyColor = .tertiaryLabelColor
            } else if isMuted {
                bodyColor = .secondaryLabelColor
            } else {
                bodyColor = .labelColor
            }

            let bodyFont = line.isNoise ? metaFont : font
            let body = line.message ?? line.text
            let bodyAttributed = NSMutableAttributedString(string: body, attributes: [
                .font: bodyFont,
                .foregroundColor: bodyColor,
                .paragraphStyle: paragraph
            ])

            if !isMuted {
                dimLongTokens(in: bodyAttributed, source: body)
            }
            result.append(bodyAttributed)

            if let location = line.location {
                result.append(NSAttributedString(string: "  (\(location))", attributes: [
                    .font: metaFont,
                    .foregroundColor: NSColor.tertiaryLabelColor,
                    .paragraphStyle: paragraph
                ]))
            }

            return FormattedLine(attributed: result, pills: pills)
        }

        private static func dimLongTokens(in attributed: NSMutableAttributedString, source: String) {
            let nsString = source as NSString
            let length = nsString.length
            var tokenStart = 0
            var index = 0
            while index <= length {
                let isEnd = index == length
                let isSpace = !isEnd && CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(nsString.character(at: index)) ?? " ")
                if isEnd || isSpace {
                    let tokenLength = index - tokenStart
                    if tokenLength >= 48 {
                        attributed.addAttribute(
                            .foregroundColor,
                            value: NSColor.secondaryLabelColor,
                            range: NSRange(location: tokenStart, length: tokenLength)
                        )
                    }
                    tokenStart = index + 1
                }
                index += 1
            }
        }

        private static func highlight(for line: LogLine, range: NSRange) -> ConsoleNSView.LineHighlight? {
            guard line.source != .system, !line.isNoise else { return nil }
            switch line.level {
            case .fault:
                return ConsoleNSView.LineHighlight(
                    range: range,
                    fill: NSColor.systemRed.withAlphaComponent(0.15),
                    bar: .systemRed
                )
            case .error:
                return ConsoleNSView.LineHighlight(
                    range: range,
                    fill: NSColor.systemRed.withAlphaComponent(0.10),
                    bar: .systemRed.withAlphaComponent(0.85)
                )
            case .warning:
                return ConsoleNSView.LineHighlight(
                    range: range,
                    fill: NSColor.systemOrange.withAlphaComponent(0.12),
                    bar: .systemOrange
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

    struct PillHighlight {
        let range: NSRange
        let fill: NSColor
    }

    static let lineSpacing: CGFloat = 1.5

    var highlights: [LineHighlight] = []
    var entryRanges: [NSRange] = []
    var pillHighlights: [PillHighlight] = []

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer else { return }
        let origin = textContainerOrigin
        let totalLength = textStorage?.length ?? 0
        guard totalLength > 0 else { return }

        let highlightedLocations = Set(highlights.map(\.range.location))
        let stripeColor = NSColor.labelColor.withAlphaComponent(0.03)
        for (index, entryRange) in entryRanges.enumerated() where index % 2 == 1 {
            guard !highlightedLocations.contains(entryRange.location) else { continue }
            guard let lineRect = rowRect(
                for: entryRange,
                isLastEntry: index == entryRanges.count - 1,
                totalLength: totalLength,
                layoutManager: layoutManager,
                textContainer: textContainer,
                origin: origin
            ) else { continue }
            guard lineRect.intersects(rect) else { continue }
            stripeColor.setFill()
            NSBezierPath(roundedRect: lineRect, xRadius: 3, yRadius: 3).fill()
        }

        for highlight in highlights {
            let isLastEntry = highlight.range.location == entryRanges.last?.location
            guard let lineRect = rowRect(
                for: highlight.range,
                isLastEntry: isLastEntry,
                totalLength: totalLength,
                layoutManager: layoutManager,
                textContainer: textContainer,
                origin: origin
            ) else { continue }
            guard lineRect.intersects(rect) else { continue }
            highlight.fill.setFill()
            NSBezierPath(roundedRect: lineRect, xRadius: 3, yRadius: 3).fill()
            highlight.bar.setFill()
            let barRect = NSRect(x: 6, y: lineRect.minY, width: 3, height: lineRect.height)
            NSBezierPath(roundedRect: barRect, xRadius: 1.5, yRadius: 1.5).fill()
        }

        for pill in pillHighlights {
            guard pill.range.location < totalLength else { continue }
            let clampedLength = min(pill.range.length, totalLength - pill.range.location)
            let clamped = NSRange(location: pill.range.location, length: max(1, clampedLength))
            let glyphRange = layoutManager.glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
            let rawRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            let font = textStorage?.attribute(.font, at: clamped.location, effectiveRange: nil) as? NSFont
            let baselineY = rawRect.minY + layoutManager.location(forGlyphAt: glyphRange.location).y
            let pillHeight = font.map { ceil($0.ascender - $0.descender) + 2 } ?? rawRect.height
            let textBottom = font.map { baselineY - $0.descender } ?? rawRect.maxY
            let pillRect = NSRect(
                x: rawRect.minX + origin.x - 2,
                y: textBottom + origin.y - pillHeight + 1,
                width: rawRect.width + 4,
                height: pillHeight
            )
            guard pillRect.intersects(rect) else { continue }
            pill.fill.setFill()
            NSBezierPath(roundedRect: pillRect, xRadius: 3, yRadius: 3).fill()
        }
    }

    private func rowRect(
        for range: NSRange,
        isLastEntry: Bool,
        totalLength: Int,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        origin: NSPoint
    ) -> NSRect? {
        guard range.location < totalLength else { return nil }
        let clampedLength = min(range.length, totalLength - range.location)
        let clamped = NSRange(location: range.location, length: max(1, clampedLength))
        let glyphRange = layoutManager.glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
        let rawRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        let trailingLineSpacing: CGFloat = isLastEntry ? 0 : Self.lineSpacing
        let contentHeight = max(0, rawRect.height - trailingLineSpacing)
        return NSRect(
            x: 6,
            y: rawRect.minY + origin.y - 1,
            width: max(0, bounds.width - 12),
            height: contentHeight + 4
        )
    }
}
