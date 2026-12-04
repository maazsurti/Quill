import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import SwiftUI

@MainActor
final class DiagnosticDecorationController {
    private weak var controller: TextViewController?
    private let overlay = DiagnosticOverlayView()

    func attach(_ controller: TextViewController) {
        guard self.controller !== controller else { return }
        self.controller = controller
        overlay.attach(controller: controller)
        guard overlay.superview !== controller.view else { return }
        overlay.frame = controller.view.bounds
        overlay.autoresizingMask = [.width, .height]
        controller.view.addSubview(overlay)
    }

    func update(diagnostics: [Diagnostic], dark: Bool) {
        guard let controller else { return }
        let text = controller.textView.string as NSString
        var severities: [Int: Diagnostic.Severity] = [:]
        for diagnostic in diagnostics {
            guard let line = diagnostic.line else { continue }
            let current = severities[line]
            if current == nil || (current == .note && diagnostic.severity != .note) {
                severities[line] = diagnostic.severity
            }
        }
        var backgrounds: [DiagnosticLineBackground] = []
        for (line, severity) in severities.sorted(by: { $0.key < $1.key }) {
            guard let offset = EditorDiagnostics.offset(line: line, column: 1, in: text) else { continue }
            let color = DiagnosticOverlayView.color(for: severity, dark: dark)
                .withAlphaComponent(dark ? 0.12 : 0.07)
            backgrounds.append(DiagnosticLineBackground(offset: offset, color: color))
        }
        controller.textView.diagnosticLineBackgrounds = backgrounds
        var emphases: [Emphasis] = []
        for diagnostic in diagnostics {
            guard let range = EditorDiagnostics.range(for: diagnostic, in: text) else { continue }
            emphases.append(Emphasis(
                range: range,
                style: .squiggle(color: DiagnosticOverlayView.color(for: diagnostic.severity, dark: dark))
            ))
        }
        controller.textView.emphasisManager?.replaceEmphases(emphases, for: EditorDiagnostics.group)
        overlay.text = text
        overlay.diagnostics = diagnostics
        overlay.dark = dark
        overlay.needsDisplay = true
    }
}

@MainActor
final class DiagnosticOverlayView: NSView {
    weak var controller: TextViewController?
    var diagnostics: [Diagnostic] = []
    var text: NSString = ""
    var dark = false

    private var bubbleFrames: [NSRect] = []
    private var bubbleMessages: [String] = []
    private var popover: NSPopover?
    private var lastAnchor: NSRect = .zero
    private var lastMessage = ""
    private weak var observedClipView: NSView?

    static func color(for severity: Diagnostic.Severity, dark: Bool) -> NSColor {
        let color: NSColor = switch severity {
        case .error: .systemRed
        case .warning: dark ? .systemYellow : .systemOrange
        case .note: .systemBlue
        }
        return color
    }

    func attach(controller: TextViewController) {
        self.controller = controller
        guard let clipView = controller.scrollView?.contentView, observedClipView !== clipView else { return }
        observedClipView = clipView
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollDidChange),
            name: NSView.boundsDidChangeNotification,
            object: clipView
        )
    }

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        ))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return bubbleFrames.contains(where: { $0.contains(point) }) ? self : nil
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = bubbleFrames.firstIndex(where: { $0.contains(point) }),
           !bubbleMessages[index].isEmpty {
            showPopover(message: bubbleMessages[index], anchor: bubbleFrames[index])
        } else {
            popover?.close()
            lastMessage = ""
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = bubbleFrames.firstIndex(where: { $0.contains(point) }) else {
            super.mouseDown(with: event)
            return
        }
        showPopover(message: bubbleMessages[index], anchor: bubbleFrames[index])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    @objc private func scrollDidChange() {
        needsDisplay = true
        popover?.close()
        lastMessage = ""
    }

    private static func message(for group: [Diagnostic]) -> String {
        let base = group.first?.message.replacingOccurrences(of: "\n", with: " ") ?? ""
        return group.count > 1 ? "\(base)  (\(group.count))" : base
    }

    private func grouped() -> [(line: Int, diagnostics: [Diagnostic])] {
        var lines: [Int: [Diagnostic]] = [:]
        for diagnostic in diagnostics {
            guard let line = diagnostic.line else { continue }
            lines[line, default: []].append(diagnostic)
        }
        return lines.keys.sorted().map { ($0, lines[$0] ?? []) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let controller, let scrollView = controller.scrollView,
              let layout = controller.textView.layoutManager else { return }
        bubbleFrames = []
        bubbleMessages = []

        for group in grouped() {
            guard let lineStart = EditorDiagnostics.offset(line: group.line, column: 1, in: text),
                  let position = layout.textLineForOffset(lineStart) else { continue }
            let lineRect = controller.textView.convert(
                NSRect(x: 0, y: position.yPos, width: 1, height: position.height),
                to: self
            )
            let y = lineRect.minY
            guard y + lineRect.height > 0, y < bounds.maxY else { continue }
            let severity = group.diagnostics.first?.severity ?? .note
            let color = Self.color(for: severity, dark: dark)
            let label = Self.message(for: group.diagnostics)
            let editorFont = controller.textView.font
            let labelFont = editorFont.withSize(editorFont.pointSize * 0.92)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [
                .font: labelFont,
                .paragraphStyle: paragraph,
                .foregroundColor: NSColor.labelColor
            ]
            let textWidth = (label as NSString).size(withAttributes: attributes).width
            let bubbleHeight = max(1, lineRect.height - 2)
            let iconSize = min(editorFont.pointSize, bubbleHeight - 2)
            let padding: CGFloat = 5
            let gap: CGFloat = 4
            let maxBubbleWidth = min(320, scrollView.frame.width - 16)
            let bubbleWidth = min(maxBubbleWidth, max(60, textWidth + iconSize + gap + padding * 2 + 2))
            let availableTextWidth = bubbleWidth - iconSize - gap - padding * 2 - 2
            let truncated = textWidth > availableTextWidth
            let lineEnd = layout.rectsFor(range: NSRange(location: lineStart, length: position.range.length))
                .last.map { controller.textView.convert($0, to: self).maxX }
            let bubbleX = min(
                scrollView.frame.maxX - bubbleWidth - 8,
                max(scrollView.frame.minX + 8, (lineEnd ?? scrollView.frame.minX) + 12)
            )
            let bubble = NSRect(
                x: bubbleX,
                y: y + (lineRect.height - bubbleHeight) / 2,
                width: bubbleWidth,
                height: bubbleHeight
            )
            let shape = NSBezierPath(
                roundedRect: bubble,
                xRadius: min(5, bubbleHeight / 2),
                yRadius: min(5, bubbleHeight / 2)
            )
            color.withAlphaComponent(dark ? 0.26 : 0.14).setFill()
            shape.fill()
            color.withAlphaComponent(0.75).setStroke()
            shape.lineWidth = 0.8
            shape.stroke()

            let symbolName: String = switch severity {
            case .error: "exclamationmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .note: "info.circle.fill"
            }
            let symbolColor: NSColor = severity == .warning ? .black : .white
            let configuration = NSImage.SymbolConfiguration(pointSize: iconSize, weight: .semibold)
                .applying(.init(paletteColors: [symbolColor, color]))
            if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                let iconRect = NSRect(
                    x: bubble.minX + padding,
                    y: bubble.midY - iconSize / 2,
                    width: iconSize,
                    height: iconSize
                )
                image.draw(in: iconRect)
            }

            let textHeight = ceil(labelFont.ascender - labelFont.descender + labelFont.leading)
            let textX = bubble.minX + padding + iconSize + gap
            label.draw(
                in: NSRect(
                    x: textX,
                    y: bubble.minY + (bubbleHeight - textHeight) / 2,
                    width: max(0, bubble.maxX - padding - textX),
                    height: textHeight
                ),
                withAttributes: attributes
            )
            bubbleFrames.append(bubble)
            bubbleMessages.append(truncated ? label : "")
        }
    }

    private func showPopover(message: String, anchor: NSRect) {
        guard !message.isEmpty else { return }
        if let popover, popover.isShown, lastMessage == message, lastAnchor == anchor { return }
        popover?.close()
        let controller = NSViewController()
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 11)
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.preferredMaxLayoutWidth = 280
        label.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 8),
            label.bottomAnchor.constraint(lessThanOrEqualTo: controller.view.bottomAnchor, constant: -8)
        ])
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: 300, height: 40)
        popover.show(relativeTo: anchor, of: self, preferredEdge: .minY)
        self.popover = popover
        lastAnchor = anchor
        lastMessage = message
    }
}
