import AppKit
import CodeEditTextView
import SwiftUI

public class BlameView: NSView {
    public static let width: CGFloat = 200

    weak var textView: TextView?
    weak var delegate: BlameViewDelegate? {
        didSet { updateLabels() }
    }

    var textColor: NSColor = .secondaryLabelColor {
        didSet { updateLabels() }
    }

    var font: NSFont = .systemFont(ofSize: 10) {
        didSet { updateLabels() }
    }

    var backgroundColor: NSColor? = .windowBackgroundColor {
        didSet { needsDisplay = true }
    }

    var borderColor: NSColor = .separatorColor {
        didSet { needsDisplay = true }
    }

    var hoverColor: NSColor = NSColor.selectedContentBackgroundColor.withAlphaComponent(0.08) {
        didSet { needsDisplay = true }
    }

    private var labels: [String: BlameLabel] = [:]
    private var labelTextCache: [String: (hunk: BlameHunk, font: NSFont, textColor: NSColor, builtAt: Date, string: NSAttributedString)] = [:]
    private var labelUpdateScheduled = false
    private var hoveredHunkID: String?
    private var trackingArea: NSTrackingArea?
    private var popover: NSPopover?

    override public var isFlipped: Bool { true }

    init(textView: TextView) {
        self.textView = textView
        super.init(frame: .zero)
        clipsToBounds = true
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityIdentifier("editor.authors")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private var hunks: [BlameHunk] {
        delegate?.blameHunks ?? []
    }

    func updateLabels() {
        guard !labelUpdateScheduled else { return }
        labelUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            labelUpdateScheduled = false
            performUpdateLabels()
        }
    }

    private func performUpdateLabels() {
        guard let textView else {
            labels.values.forEach { $0.isHidden = true }
            return
        }

        let hunks = hunks
        let now = Date()
        var visible: Set<String> = []
        if !hunks.isEmpty {
            var hunkIndexByStartLine: [Int: Int] = [:]
            for (index, hunk) in hunks.enumerated() where hunkIndexByStartLine[hunk.startLine] == nil {
                hunkIndexByStartLine[hunk.startLine] = index
            }
            for position in textView.layoutManager.linesStartingAt(max(0, bounds.minY - 60), until: bounds.maxY + 60) {
                let line = position.index + 1
                guard let hunkIndex = hunkIndexByStartLine[line],
                      hunks[hunkIndex].contains(line: line) else { continue }
                let hunk = hunks[hunkIndex]
                let label = labels[hunk.id] ?? makeLabel(for: hunk)
                visible.insert(hunk.id)
                let text: NSAttributedString
                if let cached = labelTextCache[hunk.id],
                   cached.hunk == hunk,
                   cached.font == font,
                   cached.textColor == textColor,
                   now.timeIntervalSince(cached.builtAt) < 60 {
                    text = cached.string
                } else {
                    text = attributedText(for: hunk)
                    labelTextCache[hunk.id] = (hunk, font, textColor, now, text)
                }
                if label.attributedStringValue !== text {
                    label.attributedStringValue = text
                }
                let frame = NSRect(
                    x: 8,
                    y: position.yPos + max(0, (position.height - labelHeight) / 2),
                    width: max(0, bounds.width - 16),
                    height: labelHeight
                )
                if label.frame != frame {
                    label.frame = frame
                }
                if label.isHidden {
                    label.isHidden = false
                }
            }
        }

        for (id, label) in labels where !visible.contains(id) {
            label.isHidden = true
        }
        for id in labels.keys where !hunks.contains(where: { $0.id == id }) {
            labels[id]?.removeFromSuperview()
            labels[id] = nil
        }
        for id in labelTextCache.keys where !hunks.contains(where: { $0.id == id }) {
            labelTextCache[id] = nil
        }
        needsDisplay = true
    }

    private var labelHeight: CGFloat {
        ceil(font.ascender - font.descender + font.leading + 2)
    }

    private func makeLabel(for hunk: BlameHunk) -> BlameLabel {
        let label = BlameLabel(labelWithString: "")
        label.font = font
        label.textColor = textColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.truncatesLastVisibleLine = true
        label.isBezeled = false
        label.drawsBackground = false
        label.setAccessibilityIdentifier("blame.hunk.\(hunk.startLine)")
        addSubview(label)
        labels[hunk.id] = label
        return label
    }

    private func attributedText(for hunk: BlameHunk) -> NSAttributedString {
        let text = NSMutableAttributedString(
            string: hunk.displayAuthor,
            attributes: [.font: font, .foregroundColor: textColor]
        )
        if !hunk.isUncommitted {
            text.append(NSAttributedString(
                string: "  \(Self.relativeDate(hunk.date))",
                attributes: [
                    .font: font,
                    .foregroundColor: textColor.withAlphaComponent(0.6),
                ]
            ))
        }
        return text
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .numeric
        return formatter
    }()

    static func relativeDate(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let textView else { return }

        context.saveGState()
        if let backgroundColor {
            context.setFillColor(backgroundColor.cgColor)
            context.fill(dirtyRect)
        }

        let hunks = hunks
        if let hoveredHunkID, let hovered = hunks.first(where: { $0.id == hoveredHunkID }) {
            context.setFillColor(hoverColor.cgColor)
            for position in textView.layoutManager.linesStartingAt(dirtyRect.minY, until: dirtyRect.maxY)
            where hovered.contains(line: position.index + 1) {
                context.fill(NSRect(
                    x: 0,
                    y: position.yPos,
                    width: bounds.width,
                    height: position.height
                ).pixelAligned)
            }
        }

        context.setFillColor(borderColor.withAlphaComponent(0.5).cgColor)
        for position in textView.layoutManager.linesStartingAt(dirtyRect.minY, until: dirtyRect.maxY) {
            let line = position.index + 1
            guard let hunk = hunks.first(where: { $0.contains(line: line) }),
                  hunk.startLine + hunk.lineCount - 1 == line else { continue }
            context.fill(NSRect(
                x: 0,
                y: position.yPos + position.height - 1,
                width: bounds.width,
                height: 1
            ).pixelAligned)
        }
        context.restoreGState()
    }

    override public func layout() {
        super.layout()
        updateLabels()
    }

    override public func mouseMoved(with event: NSEvent) {
        let hunk = hunk(at: convert(event.locationInWindow, from: nil))
        guard hunk?.id != hoveredHunkID else { return }
        hoveredHunkID = hunk?.id
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        guard hoveredHunkID != nil else { return }
        hoveredHunkID = nil
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hunk = hunk(at: point) else { return }
        presentPopover(for: hunk, at: point)
    }

    private func hunk(at point: NSPoint) -> BlameHunk? {
        guard let textView, point.y >= 0, point.y <= bounds.height else { return nil }
        guard let position = textView.layoutManager.linesStartingAt(point.y, until: point.y + 1)
            .first(where: { _ in true }) else {
            return nil
        }
        let line = position.index + 1
        return hunks.first(where: { $0.contains(line: line) })
    }

    private func presentPopover(for hunk: BlameHunk, at point: NSPoint) {
        popover?.close()
        let controller = NSHostingController(rootView: BlamePopover(hunk: hunk) { [weak self] in
            self?.popover?.close()
            self?.delegate?.blameViewDidRequestCommit(hunk)
        })
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.show(
            relativeTo: NSRect(x: 0, y: point.y - 8, width: bounds.width, height: 16),
            of: self,
            preferredEdge: .maxX
        )
        self.popover = popover
    }
}

private final class BlameLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct BlamePopover: View {
    let hunk: BlameHunk
    let onShowCommit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(hunk.isUncommitted ? "Not Committed Yet" : hunk.summary)
                .font(.headline)
                .textSelection(.enabled)

            if hunk.isUncommitted {
                Text("This version of the file is not committed yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                    row("Commit", hunk.shortHash, monospaced: true)
                    row("Author", hunk.author)
                    row("Email", hunk.email)
                    row("Date", hunk.date.formatted(date: .abbreviated, time: .shortened))
                }
                Button("Show Commit", action: onShowCommit)
                    .padding(.top, 4)
            }
        }
        .padding(12)
        .frame(width: 300, alignment: .leading)
        .accessibilityIdentifier("blame.popover")
    }

    private func row(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .textSelection(.enabled)
        }
    }
}
