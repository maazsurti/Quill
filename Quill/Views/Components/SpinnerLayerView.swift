import AppKit
import SwiftUI

struct SpinnerLayerView: NSViewRepresentable {
    let size: CGFloat
    let fraction: Double?
    let reduceMotion: Bool

    func makeNSView(context: Context) -> SpinnerNSView {
        let view = SpinnerNSView()
        view.configure(size: size, fraction: fraction, reduceMotion: reduceMotion)
        return view
    }

    func updateNSView(_ view: SpinnerNSView, context: Context) {
        view.configure(size: size, fraction: fraction, reduceMotion: reduceMotion)
    }
}

final class SpinnerNSView: NSView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private var fraction: Double?
    private var reduceMotion = false
    private var lineWidth: CGFloat = 2
    private var configured = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        track.fillColor = nil
        arc.fillColor = nil
        arc.lineCap = .round
        layer?.addSublayer(track)
        layer?.addSublayer(arc)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(size: CGFloat, fraction: Double?, reduceMotion: Bool) {
        let nextLineWidth = max(1.5, size / 7)
        let fractionChanged = self.fraction != fraction
        self.fraction = fraction
        self.reduceMotion = reduceMotion
        lineWidth = nextLineWidth
        track.lineWidth = nextLineWidth
        arc.lineWidth = nextLineWidth
        track.strokeColor = NSColor.secondaryLabelColor.withAlphaComponent(0.3).cgColor
        arc.strokeColor = NSColor.controlAccentColor.cgColor
        configured = true
        updatePath()
        updateArc(fractionChanged: fractionChanged)
    }

    override func layout() {
        super.layout()
        updatePath()
        updateArc(fractionChanged: false)
    }

    private func updatePath() {
        guard configured, bounds.width > 0, bounds.height > 0 else { return }
        let rect = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let path = CGPath(ellipseIn: rect, transform: nil)
        track.frame = bounds
        arc.frame = bounds
        track.path = path
        arc.path = path
    }

    private func updateArc(fractionChanged: Bool) {
        guard configured else { return }
        if let fraction {
            let target = min(max(CGFloat(fraction), 0.04), 1)
            arc.removeAnimation(forKey: "spin")
            arc.strokeEnd = target
            arc.transform = CATransform3DMakeRotation(-CGFloat.pi / 2, 0, 0, 1)
            if fractionChanged, !reduceMotion {
                let stroke = CABasicAnimation(keyPath: "strokeEnd")
                stroke.fromValue = arc.presentation()?.strokeEnd ?? target
                stroke.toValue = target
                stroke.duration = 0.15
                stroke.timingFunction = CAMediaTimingFunction(name: .linear)
                arc.add(stroke, forKey: "progress")
            }
        } else {
            arc.strokeEnd = 0.28
            arc.removeAnimation(forKey: "progress")
            if reduceMotion {
                arc.removeAnimation(forKey: "spin")
                arc.transform = CATransform3DMakeRotation(-CGFloat.pi / 2, 0, 0, 1)
            } else {
                arc.transform = CATransform3DMakeRotation(-CGFloat.pi / 2, 0, 0, 1)
                if arc.animation(forKey: "spin") == nil {
                    let spin = CABasicAnimation(keyPath: "transform.rotation")
                    spin.fromValue = -Double.pi / 2
                    spin.toValue = 3 * Double.pi / 2
                    spin.duration = 1
                    spin.repeatCount = .infinity
                    spin.timingFunction = CAMediaTimingFunction(name: .linear)
                    arc.add(spin, forKey: "spin")
                }
            }
        }
    }
}
