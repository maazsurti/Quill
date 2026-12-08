import AppKit
import CodeEditSourceEditor
import CodeEditTextView

@MainActor
final class DefinitionFlash: NSObject, TextViewCoordinator {
    private weak var controller: TextViewController?
    private var monitor: Any?
    private var pendingRange: NSRange?
    private var generation = 0
    private var shape: CAShapeLayer?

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
        textView.layoutManager.layoutLines()
        textView.scrollToRange(range, always: true, headroomLines: 3)
        guard let path = textView.layoutManager.roundedPathForRange(range, cornerRadius: 4) else { return }
        pendingRange = nil
        let layer = CAShapeLayer()
        layer.path = path.cgPathFallback
        let box = path.bounds
        layer.bounds = box
        layer.position = CGPoint(x: box.midX, y: box.midY)
        layer.fillColor = NSColor.systemYellow.withAlphaComponent(0.35).cgColor
        layer.zPosition = 1
        textView.layer?.addSublayer(layer)
        shape = layer

        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.92, 1.03, 1.0]
        scale.keyTimes = [0, 0.4, 1]
        scale.duration = 0.45
        scale.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeOut)
        ]
        layer.add(scale, forKey: "expand")

        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0.0
        fadeIn.toValue = 1.0
        fadeIn.duration = 0.08
        layer.add(fadeIn, forKey: "fadeIn")

        generation += 1
        let token = generation
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.cancel()
            }
            return event
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                self.fadeOut()
            }
        }
    }

    private func fadeOut() {
        guard let layer = shape else { return }
        generation += 1
        let token = generation
        cancelMonitor()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        fade.duration = 0.25
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        layer.add(fade, forKey: "fadeOut")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                self.removeShape()
            }
        }
    }

    private func cancel() {
        pendingRange = nil
        generation += 1
        cancelMonitor()
        removeShape()
    }

    private func removeShape() {
        shape?.removeAllAnimations()
        shape?.removeFromSuperlayer()
        shape = nil
    }

    private func cancelMonitor() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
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
