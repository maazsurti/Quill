//
//  EmphasisManager.swift
//  CodeEditTextView
//
//  Created by Tom Ludwig on 05.11.24.
//

import AppKit

/// Manages text emphases within a text view, supporting multiple styles and groups.
///
/// Text emphasis draws attention to a range of text, indicating importance.
/// This object may be used in a code editor to emphasize search results, or indicate 
/// bracket pairs, for instance.
///
/// This object is designed to allow for easy grouping of emphasis types. An outside 
/// object is responsible for managing what emphases are visible. Because it's very 
/// likely that more than one type of emphasis may occur on the document at the same
/// time, grouping allows each emphasis to be managed separately from the others by
/// each outside object without knowledge of the other's state.
public final class EmphasisManager {
    /// Internal representation of a emphasis layer with its associated text layer
    private struct EmphasisLayer: Equatable {
        var emphasis: Emphasis
        let layer: CAShapeLayer
        let textLayer: CATextLayer?

        func removeLayers() {
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
            textLayer?.removeAllAnimations()
            textLayer?.removeFromSuperlayer()
        }
    }

    private var emphasisGroups: [String: [EmphasisLayer]] = [:]
    private let activeColor: NSColor = .findHighlightColor
    private let inactiveColor: NSColor = NSColor.lightGray.withAlphaComponent(0.4)
    private var originalSelectionColor: NSColor?

    weak var textView: TextView?
    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private let highlightHorizontalPadding: CGFloat = 6
    private let textLayerLeadingInset: CGFloat = 6

    init(textView: TextView) {
        self.textView = textView
    }

    // MARK: - Add, Update, Remove

    /// Adds a single emphasis to the specified group.
    /// - Parameters:
    ///   - emphasis: The emphasis to add
    ///   - id: A group identifier
    public func addEmphasis(_ emphasis: Emphasis, for id: String) {
        addEmphases([emphasis], for: id)
    }

    /// Adds multiple emphases to the specified group.
    /// - Parameters:
    ///   - emphases: The emphases to add
    ///   - id: The group identifier
    public func addEmphases(_ emphases: [Emphasis], for id: String) {
        // Store the current selection background color if not already stored
        if originalSelectionColor == nil {
            originalSelectionColor = textView?.selectionManager.selectionBackgroundColor ?? .selectedTextBackgroundColor
        }

        let layers = emphases.map { createEmphasisLayer(for: $0) }
        emphasisGroups[id, default: []].append(contentsOf: layers)
        // Handle selections
        handleSelections(for: emphases)
        scheduleFlashFadeOut(layers: layers, id: id)
    }

    private func scheduleFlashFadeOut(layers: [EmphasisLayer], id: String) {
        // Handle flash animations
        for flashingLayer in layers.filter({ $0.emphasis.flash }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self = self else { return }
                self.applyFadeOutAnimation(to: flashingLayer.layer, textLayer: flashingLayer.textLayer) {
                    // Remove the emphasis from the group if it still exists
                    guard let emphasisIdx = self.emphasisGroups[id, default: []].firstIndex(
                        where: { $0 == flashingLayer }
                    ) else {
                        return
                    }

                    self.emphasisGroups[id, default: []][emphasisIdx].removeLayers()
                    self.emphasisGroups[id, default: []].remove(at: emphasisIdx)

                    if self.emphasisGroups[id, default: []].isEmpty {
                        self.emphasisGroups.removeValue(forKey: id)
                    }
                }
            }
        }
    }

    /// Replaces all emphases in the specified group.
    /// - Parameters:
    ///   - emphases: The new emphases
    ///   - id: The group identifier
    public func replaceEmphases(_ emphases: [Emphasis], for id: String) {
        // Store the current selection background color if not already stored
        if originalSelectionColor == nil {
            originalSelectionColor = textView?.selectionManager.selectionBackgroundColor ?? .selectedTextBackgroundColor
        }

        var remaining = emphasisGroups[id] ?? []
        var layers: [EmphasisLayer] = []
        var created: [EmphasisLayer] = []
        for emphasis in emphases {
            if let index = remaining.firstIndex(where: { $0.emphasis == emphasis }) {
                layers.append(remaining.remove(at: index))
            } else {
                let layer = createEmphasisLayer(for: emphasis)
                layers.append(layer)
                created.append(layer)
            }
        }
        for stale in remaining {
            stale.removeLayers()
        }
        if layers.isEmpty {
            emphasisGroups.removeValue(forKey: id)
        } else {
            emphasisGroups[id] = layers
        }
        handleSelections(for: emphases)
        scheduleFlashFadeOut(layers: created, id: id)
    }

    public func replaceEmphasis(_ emphasis: Emphasis, for id: String) {
        guard var group = emphasisGroups[id], group.count == 1,
              canUpdateInPlace(from: group[0].emphasis.style, to: emphasis.style),
              let path = makeShapePath(forStyle: emphasis.style, range: emphasis.range, padded: emphasis.emphasizesText) else {
            replaceEmphases([emphasis], for: id)
            return
        }
        group[0].emphasis = emphasis
        emphasisGroups[id] = group
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if #available(macOS 14.0, *) {
            group[0].layer.path = path.cgPath
        } else {
            group[0].layer.path = path.cgPathFallback
        }
        let bounds = path.bounds
        group[0].layer.bounds = bounds
        group[0].layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        if let textLayer = group[0].textLayer, let frame = textLayerFrame(for: emphasis) {
            textLayer.frame = frame
            if let original = textView?.textStorage?.attributedSubstring(from: emphasis.range) {
                updateTextLayer(textLayer, with: original, emphasis: emphasis)
            }
        }
        CATransaction.commit()
    }

    /// Plays a brief pop on every emphasis in a group.
    public func popEmphasis(for id: String) {
        guard let layers = emphasisGroups[id] else { return }
        for emphasis in layers {
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [1.06, 0.98, 1.0]
            scale.keyTimes = [0, 0.55, 1]
            scale.duration = 0.16
            scale.timingFunctions = [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .easeInEaseOut)
            ]
            emphasis.layer.add(scale, forKey: "popEmphasis")
            emphasis.textLayer?.add(scale, forKey: "popEmphasis")
        }
    }

    /// Updates the emphases for a group by transforming the existing array.
    /// - Parameters:
    ///   - id: The group identifier
    ///   - transform: The transformation to apply to the existing emphases
    public func updateEmphases(for id: String, _ transform: ([Emphasis]) -> [Emphasis]) {
        let existingEmphases = emphasisGroups[id, default: []].map { $0.emphasis }
        let newEmphases = transform(existingEmphases)
        replaceEmphases(newEmphases, for: id)
    }

    private func canUpdateInPlace(from old: EmphasisStyle, to new: EmphasisStyle) -> Bool {
        switch (old, new) {
        case (.highlight, .highlight), (.outline, .outline):
            return old == new
        default:
            return false
        }
    }

    /// Removes all emphases for the given group.
    /// - Parameter id: The group identifier
    public func removeEmphases(for id: String) {
        emphasisGroups[id]?.forEach { emphasis in
            emphasis.removeLayers()
        }
        emphasisGroups[id] = nil

        textView?.layer?.layoutIfNeeded()
    }

    /// Removes all emphases for all groups.
    public func removeAllEmphases() {
        emphasisGroups.keys.forEach { removeEmphases(for: $0) }
        emphasisGroups.removeAll()

        // Restore original selection emphasizing
        if let originalColor = originalSelectionColor {
            textView?.selectionManager.selectionBackgroundColor = originalColor
        }
        originalSelectionColor = nil
    }

    /// Gets all emphases for a given group.
    /// - Parameter id: The group identifier
    /// - Returns: Array of emphases in the group
    public func getEmphases(for id: String) -> [Emphasis] {
        emphasisGroups[id, default: []].map(\.emphasis)
    }

    // MARK: - Drawing Layers

    /// Updates the positions and bounds of all emphasis layers to match the current text layout.
    public func updateLayerBackgrounds() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let textLength = textView?.textStorage?.length ?? 0
        for emphasis in emphasisGroups.flatMap(\.value) {
            guard emphasis.emphasis.range.location >= 0,
                  NSMaxRange(emphasis.emphasis.range) <= textLength else {
                continue
            }
            guard let shapePath = makeShapePath(
                forStyle: emphasis.emphasis.style,
                range: emphasis.emphasis.range,
                padded: emphasis.emphasis.emphasizesText
            ) else {
                continue
            }
            if #available(macOS 14.0, *) {
                emphasis.layer.path = shapePath.cgPath
            } else {
                emphasis.layer.path = shapePath.cgPathFallback
            }

            // Update bounds and position
            if let cgPath = emphasis.layer.path {
                let boundingBox = cgPath.boundingBox
                emphasis.layer.bounds = boundingBox
                emphasis.layer.position = CGPoint(x: boundingBox.midX, y: boundingBox.midY)
            }

            // Update text layer if it exists
            if let textLayer = emphasis.textLayer, let frame = textLayerFrame(for: emphasis.emphasis) {
                textLayer.frame = frame
            }
        }
    }

    private func createEmphasisLayer(for emphasis: Emphasis) -> EmphasisLayer {
        guard let shapePath = makeShapePath(forStyle: emphasis.style, range: emphasis.range, padded: emphasis.emphasizesText) else {
            return EmphasisLayer(emphasis: emphasis, layer: CAShapeLayer(), textLayer: nil)
        }

        let layer = createShapeLayer(shapePath: shapePath, emphasis: emphasis)
        textView?.layer?.insertSublayer(layer, at: 1)
        if case .squiggle = emphasis.style, !emphasis.flash, !reduceMotion {
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0
            fadeIn.toValue = 1
            fadeIn.duration = 0.18
            fadeIn.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fadeIn, forKey: "fadeInAnimation")
        }

        let textLayer = createTextLayer(for: emphasis)
        if let textLayer = textLayer {
            textView?.layer?.addSublayer(textLayer)
        }

        if emphasis.inactive == false && emphasis.style == .standard {
            applyPopAnimation(to: layer)
        }

        return EmphasisLayer(emphasis: emphasis, layer: layer, textLayer: textLayer)
    }

    private func makeShapePath(
        forStyle emphasisStyle: EmphasisStyle,
        range: NSRange,
        padded: Bool = false
    ) -> NSBezierPath? {
        switch emphasisStyle {
        case .highlight where padded:
            guard let path = textView?.layoutManager.roundedPathForRange(
                range,
                cornerRadius: emphasisStyle.shapeRadius
            ) else { return nil }
            let bounds = path.bounds.insetBy(dx: -highlightHorizontalPadding, dy: 0).integral
            return NSBezierPath(
                roundedRect: bounds,
                xRadius: emphasisStyle.shapeRadius,
                yRadius: emphasisStyle.shapeRadius
            )
        case .standard, .outline, .highlight:
            return textView?.layoutManager.roundedPathForRange(range, cornerRadius: emphasisStyle.shapeRadius)
        case .squiggle:
            return makeSquigglePath(range: range)
        case .underline, .dottedUnderline:
            guard let layoutManager = textView?.layoutManager else {
                return nil
            }
            let lineHeight = layoutManager.estimateLineHeight()
            let lineBottomPadding = (lineHeight - (lineHeight / layoutManager.lineHeightMultiplier)) / 4
            let path = NSBezierPath()
            for rect in layoutManager.rectsFor(range: range) {
                path.move(to: NSPoint(x: rect.minX, y: rect.maxY - lineBottomPadding))
                path.line(to: NSPoint(x: rect.maxX, y: rect.maxY - lineBottomPadding))
            }
            return path
        }
    }

    private func makeSquigglePath(range: NSRange) -> NSBezierPath? {
        guard let layoutManager = textView?.layoutManager else { return nil }
        let lineHeight = layoutManager.estimateLineHeight()
        let padding = (lineHeight - (lineHeight / layoutManager.lineHeightMultiplier)) / 4
        let amplitude: CGFloat = 1.25
        let halfPeriod: CGFloat = 3
        let path = NSBezierPath()
        for rect in layoutManager.rectsFor(range: range) {
            let width = max(rect.width, 8)
            let baseY = rect.maxY - padding - amplitude
            let startX = rect.minX
            path.move(to: NSPoint(x: startX, y: baseY + amplitude))
            var x = startX
            var isPeak = false
            while x < startX + width {
                x = min(x + halfPeriod, startX + width)
                path.line(to: NSPoint(x: x, y: baseY + (isPeak ? amplitude : 0)))
                isPeak.toggle()
            }
        }
        return path
    }

    private func createShapeLayer(shapePath: NSBezierPath, emphasis: Emphasis) -> CAShapeLayer {
        let layer = CAShapeLayer()

        switch emphasis.style {
        case .standard:
            layer.cornerRadius = 4.0
            layer.fillColor = (emphasis.inactive ? inactiveColor : activeColor).cgColor
            layer.shadowColor = .black
            layer.shadowOpacity = emphasis.inactive ? 0.0 : 0.5
            layer.shadowOffset = CGSize(width: 0, height: 1.5)
            layer.shadowRadius = 1.5
            layer.opacity = 1.0
            layer.zPosition = emphasis.inactive ? 0 : 1
        case .squiggle(let color):
            layer.lineWidth = 1.2
            layer.lineCap = .butt
            layer.strokeColor = color.cgColor
            layer.fillColor = nil
            layer.opacity = emphasis.flash ? 0.0 : 1.0
            layer.zPosition = 1
        case .underline(let color):
            layer.lineWidth = 1.0
            layer.lineCap = .round
            layer.strokeColor = color.cgColor
            layer.fillColor = nil
            layer.opacity = emphasis.flash ? 0.0 : 1.0
            layer.zPosition = 1
        case .dottedUnderline(let color):
            layer.lineWidth = 1.0
            layer.lineCap = .round
            layer.lineDashPattern = [1, 2]
            layer.strokeColor = color.cgColor
            layer.fillColor = nil
            layer.opacity = emphasis.flash ? 0.0 : 1.0
            layer.zPosition = 1
        case let .outline(color, shouldFill):
            layer.cornerRadius = 2.5
            layer.borderColor = color.cgColor
            layer.borderWidth = 0.5
            layer.fillColor = shouldFill ? color.cgColor : nil
            layer.opacity = emphasis.flash ? 0.0 : 1.0
            layer.zPosition = 1
        case let .highlight(color, cornerRadius):
            layer.cornerRadius = cornerRadius
            layer.fillColor = color.cgColor
            layer.shadowOpacity = 0
            layer.opacity = 1.0
            layer.zPosition = 1
            layer.rasterizationScale = NSScreen.main?.backingScaleFactor ?? 2
            layer.shouldRasterize = true
        }

        if #available(macOS 14.0, *) {
            layer.path = shapePath.cgPath
        } else {
            layer.path = shapePath.cgPathFallback
        }

        // Set bounds of the layer; needed for the scale animation
        if let cgPath = layer.path {
            let boundingBox = cgPath.boundingBox
            layer.bounds = boundingBox
            layer.position = CGPoint(x: boundingBox.midX, y: boundingBox.midY)
        }

        return layer
    }

    private func textLayerFrame(for emphasis: Emphasis) -> CGRect? {
        guard let layoutManager = textView?.layoutManager,
              let path = layoutManager.roundedPathForRange(emphasis.range) else { return nil }
        var frame = path.bounds
        if case .highlight = emphasis.style {
            frame.origin.x -= textLayerLeadingInset
            frame.origin.y -= 1
            frame.size.width += 8
        } else {
            frame.origin.y += 1
        }
        return frame
    }

    private func createTextLayer(for emphasis: Emphasis) -> CATextLayer? {
        let drawsText = switch emphasis.style {
        case .standard: true
        case .highlight: emphasis.emphasizesText
        default: false
        }
        guard drawsText,
              let textView = textView,
              let originalString = textView.textStorage?.attributedSubstring(from: emphasis.range),
              let frame = textLayerFrame(for: emphasis) else {
            return nil
        }

        // Create text layer
        let textLayer = CATextLayer()
        textLayer.frame = frame
        textLayer.backgroundColor = NSColor.clear.cgColor
        textLayer.contentsScale = textView.window?.screen?.backingScaleFactor ?? 2.0
        textLayer.allowsFontSubpixelQuantization = true
        textLayer.alignmentMode = .left
        textLayer.isWrapped = false
        textLayer.zPosition = 2

        // Get the font from the attributed string
        if let font = originalString.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
            textLayer.font = font
        } else {
            textLayer.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        }

        updateTextLayer(textLayer, with: originalString, emphasis: emphasis)
        return textLayer
    }

    private func updateTextLayer(
        _ textLayer: CATextLayer,
        with originalString: NSAttributedString,
        emphasis: Emphasis
    ) {
        let text = NSMutableAttributedString(attributedString: originalString)
        let color: NSColor = if case .highlight = emphasis.style {
            getInactiveTextColor()
        } else {
            emphasis.inactive ? getInactiveTextColor() : .black
        }
        if case .highlight = emphasis.style,
           let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
           let larger = NSFont(descriptor: font.fontDescriptor, size: font.pointSize + 1) {
            let range = NSRange(location: 0, length: text.length)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            text.addAttribute(.font, value: larger, range: range)
            text.addAttribute(.paragraphStyle, value: paragraph, range: range)
        }
        text.addAttribute(
            .foregroundColor,
            value: color,
            range: NSRange(location: 0, length: text.length)
        )
        textLayer.string = text
        if case .highlight = emphasis.style {
            textLayer.frame.size.width = ceil(text.size().width) + 0.5
        }
    }

    private func getInactiveTextColor() -> NSColor {
        if textView?.effectiveAppearance.name == .darkAqua {
            return .white
        }
        return .black
    }

    // MARK: - Animations

    private func applyPopAnimation(to layer: CALayer) {
        let scaleAnimation = CAKeyframeAnimation(keyPath: "transform.scale")
        scaleAnimation.values = [1.0, 1.25, 1.0]
        scaleAnimation.keyTimes = [0, 0.3, 1]
        scaleAnimation.duration = 0.1
        scaleAnimation.timingFunctions = [CAMediaTimingFunction(name: .easeOut)]

        layer.add(scaleAnimation, forKey: "popAnimation")
    }

    private func applyFadeOutAnimation(to layer: CALayer, textLayer: CATextLayer?, completion: @escaping () -> Void) {
        let fadeAnimation = CABasicAnimation(keyPath: "opacity")
        fadeAnimation.fromValue = 1.0
        fadeAnimation.toValue = 0.0
        fadeAnimation.duration = 0.1
        fadeAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fadeAnimation.fillMode = .forwards
        fadeAnimation.isRemovedOnCompletion = false

        layer.add(fadeAnimation, forKey: "fadeOutAnimation")

        if let textLayer = textLayer, let textFadeAnimation = fadeAnimation.copy() as? CABasicAnimation {
            textLayer.add(textFadeAnimation, forKey: "fadeOutAnimation")
            textLayer.add(textFadeAnimation, forKey: "fadeOutAnimation")
        }

        // Remove both layers after animation completes
        DispatchQueue.main.asyncAfter(deadline: .now() + fadeAnimation.duration) {
            layer.removeFromSuperlayer()
            textLayer?.removeFromSuperlayer()
            completion()
        }
    }

    /// Handles selection of text ranges for emphases where select is true
    private func handleSelections(for emphases: [Emphasis]) {
        let selectableRanges = emphases.filter(\.selectInDocument).map(\.range)
        guard let textView, !selectableRanges.isEmpty else { return }

        textView.selectionManager.setSelectedRanges(selectableRanges)
        textView.scrollSelectionToVisible()
        textView.needsDisplay = true
    }
}
