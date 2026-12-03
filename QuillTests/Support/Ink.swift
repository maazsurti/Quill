import AppKit

struct InkStats {
    let strong: Double
    let weak: Double
    let boundingBox: CGRect?
}

enum Ink {
    static func luminance(_ color: NSColor) -> Double {
        0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
    }

    static func sample(_ rep: NSBitmapImageRep, _ rect: CGRect, in size: CGSize) -> InkStats {
        let scale = CGFloat(rep.pixelsWide) / size.width
        var pixels: [(CGFloat, CGFloat, CGFloat)] = []
        let xRange = Int(rect.minX * scale)..<max(Int(rect.maxX * scale), Int(rect.minX * scale) + 1)
        let yRange = Int((size.height - rect.maxY) * scale)..<max(Int((size.height - rect.minY) * scale), Int((size.height - rect.maxY) * scale) + 1)
        for x in xRange {
            for y in yRange {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                pixels.append((CGFloat(x), CGFloat(y), luminance(color) * color.alphaComponent))
            }
        }
        guard !pixels.isEmpty else { return InkStats(strong: 0, weak: 0, boundingBox: nil) }

        let background = modalLuminance(pixels)
        var strong = 0
        var weak = 0
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for (x, y, value) in pixels {
            let delta = abs(value - background)
            if delta > 0.25 { strong += 1 } else if delta > 0.08 { weak += 1 }
            guard delta > 0.25 else { continue }
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
        }
        let box: CGRect? = strong == 0
            ? nil
            : CGRect(
                x: minX / scale,
                y: (size.height * scale - maxY - 1) / scale,
                width: (maxX - minX + 1) / scale,
                height: (maxY - minY + 1) / scale
            )
        return InkStats(
            strong: Double(strong) / Double(pixels.count),
            weak: Double(weak) / Double(pixels.count),
            boundingBox: box
        )
    }

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private static func modalLuminance(_ pixels: [(CGFloat, CGFloat, CGFloat)]) -> CGFloat {
        var buckets: [Int: Int] = [:]
        for (_, _, value) in pixels {
            buckets[Int((value * 50).rounded()), default: 0] += 1
        }
        let modal = buckets.max { $0.value < $1.value }?.key ?? 50
        return CGFloat(modal) / 50
    }
}
