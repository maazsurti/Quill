import AppKit
import CodeEditTextView
import SwiftUI

@MainActor
enum SnapshotAppearance: String, CaseIterable, Sendable {
    case light
    case dark

    var nsAppearance: NSAppearance? {
        NSAppearance(named: rawValue == "dark" ? .darkAqua : .aqua)
    }

    var suffix: String { rawValue }

    var isDark: Bool { self == .dark }
}

@MainActor
final class MetricBox {
    var values: [String: CGRect] = [:]
}

@MainActor
final class SnapshotHost<Content: View> {
    static var directory: URL {
        URL(fileURLWithPath: "/tmp/quill-snapshots", isDirectory: true)
    }

    let size: CGSize
    let appearance: SnapshotAppearance
    let box = MetricBox()
    let hostingView: NSHostingView<LayoutMetricsReader<AnyView>>

    init(
        size: CGSize,
        appearance: SnapshotAppearance,
        @ViewBuilder content: () -> Content
    ) {
        self.size = size
        self.appearance = appearance
        let box = box
        let reader = LayoutMetricsReader(onMetrics: { box.values = $0 }) {
            AnyView(
                content()
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, appearance.isDark ? .dark : .light)
            )
        }
        hostingView = NSHostingView(rootView: reader)
    }

    func render(settlingPasses: Int = 6) {
        hostingView.appearance = appearance.nsAppearance
        hostingView.frame = CGRect(origin: .zero, size: size)
        for _ in 0..<settlingPasses {
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        hostingView.display()
        hostingView.layoutSubtreeIfNeeded()
    }

    var metrics: [String: CGRect] { box.values }

    func metric(_ name: String) -> CGRect? { box.values[name] }

    func bitmap(scale: CGFloat = 2) throws -> NSBitmapImageRep {
        let pdf = hostingView.dataWithPDF(inside: hostingView.bounds)
        guard let provider = CGDataProvider(data: pdf as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1)
        else {
            throw SnapshotError.encodingFailed(name: "pdf")
        }

        let width = Int(size.width * scale)
        let height = Int(size.height * scale)
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw SnapshotError.encodingFailed(name: "context")
        }

        context.setFillColor((appearance.isDark ? NSColor.black : NSColor.white).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.drawPDFPage(page)
        guard let image = context.makeImage() else {
            throw SnapshotError.encodingFailed(name: "image")
        }
        return NSBitmapImageRep(cgImage: image)
    }

    func pngData() throws -> Data {
        for attempt in 0..<4 {
            if let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) {
                hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    return data
                }
            }
            if attempt < 3 { render(settlingPasses: 4) }
        }
        throw SnapshotError.encodingFailed(name: "png")
    }

    func settleEditor(timeout: Duration = .seconds(8)) async throws {
        var elapsed = Duration.zero
        var colouredRenders = 0
        while elapsed < timeout {
            guard let textView: CodeEditTextView.TextView = hostingView.descendants(of: CodeEditTextView.TextView.self).first else {
                try await Task.sleep(for: .milliseconds(100))
                elapsed += .milliseconds(100)
                render(settlingPasses: 2)
                continue
            }
            guard let storage = textView.textStorage else { return }
            if storage.length > 0, Self.foregroundColours(in: storage).count > 1 {
                colouredRenders += 1
                render(settlingPasses: 3)
                if colouredRenders >= 2 { return }
            } else {
                colouredRenders = 0
                render(settlingPasses: 2)
            }
            try await Task.sleep(for: .milliseconds(100))
            elapsed += .milliseconds(100)
        }
        throw SnapshotError.editorTimedOut
    }

    private static func foregroundColours(in storage: NSTextStorage) -> Set<String> {
        var colours: Set<String> = []
        storage.enumerateAttribute(
            .foregroundColor,
            in: NSRange(location: 0, length: storage.length)
        ) { value, _, _ in
            if let colour = value as? NSColor {
                colours.insert(colour.description)
            }
        }
        return colours
    }

    @discardableResult
    func writePNG(named name: String) throws -> URL {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let url = Self.directory.appendingPathComponent("\(name)-\(appearance.suffix).png")
        try pngData().write(to: url, options: .atomic)
        return url
    }
}

enum SnapshotError: Error {
    case encodingFailed(name: String)
    case editorTimedOut
}
