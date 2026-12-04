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
    private var hoverFrames: [(rect: NSRect, message: String)] = []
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
        if let hit = hoverFrames.first(where: { $0.rect.contains(point) })
            ?? zip(bubbleFrames, bubbleMessages).first(where: { $0.0.contains(point) }).map({ (rect: $0.0, message: $0.1) }) {
            showPopover(message: hit.message, anchor: hit.rect)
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
        hoverFrames = []

        for group in grouped() {
            guard let lineStart = EditorDiagnostics.offset(line: group.line, column: 1, in: text),
                  let position = layout.textLineForOffset(lineStart) else { continue }
            let lineRect = controller.textView.convert(
                NSRect(x: 0, y: position.yPos, width: 1, height: position.height),
                to: self
            )
            let y = lineRect.minY
            guard y + lineRect.height > 0, y < bounds.maxY else { continue }
            let color = Self.color(for: group.diagnostics.first?.severity ?? .note, dark: dark)

            for diagnostic in group.diagnostics {
                guard let range = EditorDiagnostics.range(for: diagnostic, in: text) else { continue }
                for rect in layout.rectsFor(range: range) {
                    let converted = controller.textView.convert(rect, to: self)
                    hoverFrames.append((
                        NSRect(
                            x: converted.minX,
                            y: y,
                            width: max(converted.width, 8),
                            height: lineRect.height
                        ),
                        diagnostic.message
                    ))
                }
            }

            let label = Self.message(for: group.diagnostics)
            let font = NSFont.systemFont(ofSize: 10)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
            let textWidth = (label as NSString).size(withAttributes: attributes).width
            let bubbleWidth = min(280, max(70, textWidth + 24))
            let bubbleHeight: CGFloat = 17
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
            let shape = NSBezierPath(roundedRect: bubble, xRadius: 5, yRadius: 5)
            color.withAlphaComponent(dark ? 0.26 : 0.14).setFill()
            shape.fill()
            color.withAlphaComponent(0.75).setStroke()
            shape.lineWidth = 0.8
            shape.stroke()

            let icon = NSRect(x: bubble.minX + 4, y: bubble.minY + 4, width: 9, height: 9)
            color.setFill()
            NSBezierPath(ovalIn: icon).fill()
            ("!" as NSString).draw(in: icon, withAttributes: [
                .font: NSFont.boldSystemFont(ofSize: 8),
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraph
            ])
            label.draw(
                in: NSRect(
                    x: bubble.minX + 17,
                    y: bubble.minY + 2,
                    width: bubble.width - 20,
                    height: bubble.height - 3
                ),
                withAttributes: attributes
            )
            bubbleFrames.append(bubble)
            bubbleMessages.append(label)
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
