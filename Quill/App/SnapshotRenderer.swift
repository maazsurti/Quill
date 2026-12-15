import AppKit
import Darwin
import Foundation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum SnapshotRenderer {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private final class Flag {
        var done = false
    }

    static var outputDirectory: URL? {
        guard let raw = ProcessInfo.processInfo.environment["QUILL_SNAPSHOT_OUT"], raw.isEmpty == false else { return nil }
        return URL(fileURLWithPath: raw, isDirectory: true)
    }

    static var fixturesDirectory: URL {
        if let raw = ProcessInfo.processInfo.environment["QUILL_SNAPSHOT_FIXTURES"], raw.isEmpty == false {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        return URL(fileURLWithPath: "/private/tmp/quill-snapshot-fixtures", isDirectory: true)
    }

    static func exitIfRequested() {
        guard outputDirectory != nil else { return }
        MainActor.assumeIsolated {
            let code = run()
            Darwin.exit(code)
        }
    }

    private static let allScenarios = [
        "welcome-collapsed",
        "welcome-expanded",
        "welcome-minimum",
        "welcome-18pt",
        "finder-collapsed",
        "finder-results",
        "finder-nomatch",
        "pdf-toolbar",
    ]

    private static func run() -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        log("SNAPSHOT policy=\(NSApplication.shared.activationPolicy().rawValue)")
        guard let out = outputDirectory else { return 2 }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let requested = requestedScenarios()
        log("SNAPSHOT out=\(out.path) scenarios=\(requested.joined(separator: ","))")
        var failures = 0
        for name in requested {
            log("SNAPSHOT START \(name)")
            do {
                let url = try captureScenario(name, out: out)
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? -1
                log("SNAPSHOT DONE \(name) path=\(url.path) bytes=\(size)")
            } catch {
                failures += 1
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                let text = "scenario=\(name)\nerror=\(message)\n"
                try? Data(text.utf8).write(to: out.appendingPathComponent("\(name).txt"))
                log("SNAPSHOT FAIL \(name) error=\(message)")
            }
        }
        log("SNAPSHOT COMPLETE failures=\(failures)")
        return failures == 0 ? 0 : 1
    }

    private static func requestedScenarios() -> [String] {
        guard let raw = ProcessInfo.processInfo.environment["QUILL_SNAPSHOT_SCENARIOS"] else { return allScenarios }
        let names = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.isEmpty == false }
        return names.isEmpty ? allScenarios : names
    }

    private static func log(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private static func captureScenario(_ name: String, out: URL) throws -> URL {
        switch name {
        case "welcome-collapsed":
            return try captureWelcome(name: name, out: out, size: NSSize(width: 760, height: 460), expanded: false, chrome18: false)
        case "welcome-expanded":
            return try captureWelcome(name: name, out: out, size: NSSize(width: 760, height: 460), expanded: true, chrome18: false)
        case "welcome-minimum":
            return try captureWelcome(name: name, out: out, size: NSSize(width: 580, height: 370), expanded: false, chrome18: false)
        case "welcome-18pt":
            return try captureWelcome(name: name, out: out, size: NSSize(width: 760, height: 460), expanded: false, chrome18: true)
        case "finder-collapsed":
            return try captureFinder(name: name, out: out, query: "")
        case "finder-results":
            return try captureFinder(name: name, out: out, query: "AddAddress")
        case "finder-nomatch":
            return try captureFinder(name: name, out: out, query: "zzzzqqqq")
        case "pdf-toolbar":
            return try capturePDF(name: name, out: out)
        default:
            throw Failure(message: "Unknown scenario \(name).")
        }
    }

    private static func welcomeFixtureURLs() -> [URL] {
        let base = fixturesDirectory.appendingPathComponent("welcome", isDirectory: true)
        return ["AlphaApp", "BetaApp", "GammaApp", "MissingApp"].map { base.appendingPathComponent($0, isDirectory: true) }
    }

    private static func captureWelcome(name: String, out: URL, size: NSSize, expanded: Bool, chrome18: Bool) throws -> URL {
        var restoreChrome: (() -> Void)?
        if chrome18 {
            let standard = UserDefaults.standard
            let old = standard.object(forKey: ChromeText.storageKey)
            standard.set(18.0, forKey: ChromeText.storageKey)
            restoreChrome = {
                if let old {
                    standard.set(old, forKey: ChromeText.storageKey)
                } else {
                    standard.removeObject(forKey: ChromeText.storageKey)
                }
            }
            log("WELCOME chrome set=18 old=\(String(describing: old))")
        }
        defer { restoreChrome?() }

        var restoreDestination: (() -> Void)?
        if expanded {
            restoreDestination = seedDestinationForExpanded()
        }
        defer { restoreDestination?() }

        let view = WelcomeView(onNewProject: {}, onOpen: { _ in }, snapshotSelectorHover: expanded)
            .frame(width: size.width, height: size.height)
        let hosted = makeWindow(size: size, rootView: view)
        defer { hosted.window.close() }
        pump(seconds: 0.8)
        fixFrame(hosted.window, size: size)
        pump(seconds: 0.4)
        hosted.window.layoutIfNeeded()
        hosted.hosting.layoutSubtreeIfNeeded()
        logFrames(hosted.hosting, label: "\(name) before")
        if expanded {
            pump(seconds: 0.6)
            hosted.window.layoutIfNeeded()
            hosted.hosting.layoutSubtreeIfNeeded()
            logFrames(hosted.hosting, label: "\(name) after-hover")
        }
        return try writePNG(name: name, out: out, hosting: hosted.hosting, window: hosted.window)
    }

    private static func seedDestinationForExpanded() -> () -> Void {
        guard let url = welcomeFixtureURLs().first else { return {} }
        let base = (try? ProjectLocator.locate(url))?.url ?? url
        let path = base.standardizedFileURL.path
        let idKey = "Quill.destination.\(path)"
        let dataKey = "Quill.destinationData.\(path)"
        let standard = UserDefaults.standard
        let oldID = standard.object(forKey: idKey)
        let oldData = standard.object(forKey: dataKey)
        let destination = Destination(id: "snapshot-simulator-1", name: "iPhone 16", kind: .simulator, platform: .iOS, osVersion: "26.0", isBooted: true)
        standard.set(destination.id, forKey: idKey)
        if let data = try? JSONEncoder().encode(CachedDestination(destination)) {
            standard.set(data, forKey: dataKey)
        }
        log("WELCOME destination seeded idKey=\(idKey)")
        return {
            if let oldID {
                standard.set(oldID, forKey: idKey)
            } else {
                standard.removeObject(forKey: idKey)
            }
            if let oldData {
                standard.set(oldData, forKey: dataKey)
            } else {
                standard.removeObject(forKey: dataKey)
            }
        }
    }

    private static func captureFinder(name: String, out: URL, query: String) throws -> URL {
        let root = fixturesDirectory.appendingPathComponent("finder", isDirectory: true)
        let store = FinderIndexStore()
        store.prepare(root: root, dependencies: [], container: nil, scheme: nil)
        let model = FileFinderModel(index: store)
        model.load(openFiles: [], activeFileURL: nil)
        let controller = WorkspaceController(projectURL: root)
        let indexed = pump(until: 10) { model.isIndexing == false }
        log("FINDER \(name) indexed=\(indexed) emptyResults=\(model.results.count)")
        if indexed == false {
            throw Failure(message: "Finder indexing timed out.")
        }
        if query.isEmpty == false {
            model.query = query
            let flag = Flag()
            Task { @MainActor in
                await model.waitForSearch()
                flag.done = true
            }
            let settled = pump(until: 10) { flag.done }
            pump(seconds: 0.3)
            log("FINDER \(name) query=\(query) settled=\(settled) results=\(model.results.count) names=\(model.results.prefix(6).map(\.file.name).joined(separator: ","))")
            if settled == false {
                throw Failure(message: "Finder search timed out for query \(query).")
            }
        }
        let view = FileFinderView(controller: controller, finder: model, maxHeight: 420, availableWidth: 700)
        let size = NSSize(width: 760, height: 520)
        let rooted = view
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(LinearGradient(colors: [Color(white: 0.94), Color(white: 0.84)], startPoint: .top, endPoint: .bottom))
            .environment(\.colorScheme, .light)
        let hosted = makeWindow(size: size, rootView: rooted, appearanceName: .aqua)
        defer { hosted.window.close() }
        pump(seconds: 0.7)
        fixFrame(hosted.window, size: size)
        presentOnScreen(hosted.window, size: size)
        pump(seconds: 0.9)
        hosted.window.layoutIfNeeded()
        hosted.hosting.layoutSubtreeIfNeeded()
        logFrames(hosted.hosting, label: name)
        log("FINDER \(name) results=\(model.results.count) query=\(model.query)")
        return try writePNG(name: name, out: out, hosting: hosted.hosting, window: hosted.window)
    }

    private static func capturePDF(name: String, out: URL) throws -> URL {
        let url = fixturesDirectory.appendingPathComponent("sample.pdf")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Failure(message: "Missing PDF fixture at \(url.path).")
        }
        let view = PDFPreviewView(url: url)
        let size = NSSize(width: 800, height: 600)
        let hosted = makeWindow(size: size, rootView: view)
        defer { hosted.window.close() }
        let loaded = pump(until: 10) {
            guard let pdf = findPDFView(in: hosted.hosting) else { return false }
            return (pdf.document?.pageCount ?? 0) >= 4 && pdf.currentPage != nil
        }
        pump(seconds: 0.6)
        fixFrame(hosted.window, size: size)
        if let pdf = findPDFView(in: hosted.hosting) {
            pdf.needsDisplay = true
        }
        presentOnScreen(hosted.window, size: size)
        pump(seconds: 2.0)
        hosted.window.layoutIfNeeded()
        hosted.hosting.layoutSubtreeIfNeeded()
        if let pdf = findPDFView(in: hosted.hosting) {
            let pageIndex = pdf.currentPage.flatMap { pdf.document?.index(for: $0) } ?? -1
            log("PDF pages=\(pdf.document?.pageCount ?? -1) current=\(pageIndex) scale=\(pdf.scaleFactor)")
        }
        log("PDF \(name) loaded=\(loaded)")
        if loaded == false {
            throw Failure(message: "PDF did not load 4 pages before timeout.")
        }
        let bounds = NSRect(origin: .zero, size: hosted.window.contentView?.bounds.size ?? hosted.hosting.bounds.size)
        var data = try pngData(from: hosted.hosting, bounds: bounds)
        if let pdf = findPDFView(in: hosted.hosting), let page = pdf.currentPage ?? pdf.document?.page(at: 0) {
            data = compositePDFPage(page, pdfView: pdf, hosting: hosted.hosting, bounds: bounds, data: data)
        }
        let pngURL = out.appendingPathComponent("\(name).png")
        try data.write(to: pngURL)
        log("PNG \(name) points=\(Int(bounds.width))x\(Int(bounds.height)) backing=\(hosted.window.backingScaleFactor)")
        return pngURL
    }

    private static func compositePDFPage(_ page: PDFPage, pdfView: PDFView, hosting: NSView, bounds: NSRect, data: Data) -> Data {
        let pageBox = page.bounds(for: .mediaBox)
        let thumb = page.thumbnail(of: pageBox.size, for: .mediaBox)
        guard let thumbCG = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let baseCG = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return data }
        let pdfRect = pdfView.convert(pdfView.bounds, to: hosting)
        let scale = pdfView.scaleFactor
        let width = pageBox.width * scale
        let height = pageBox.height * scale
        let rect = NSRect(
            x: pdfRect.minX + (pdfRect.width - width) / 2,
            y: pdfRect.minY + (pdfRect.height - height) / 2,
            width: width,
            height: height
        )
        log("PDF composite pageRect=\(Int(rect.minX)),\(Int(rect.minY)) \(Int(width))x\(Int(height)) scale=\(scale) thumb=\(thumbCG.width)x\(thumbCG.height) measured=\(String(describing: measuredWhitePageRect(baseCG)))")
        let pixelWidth = baseCG.width
        let pixelHeight = baseCG.height
        let pixelScale = CGFloat(pixelWidth) / bounds.width
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return data }
        context.draw(baseCG, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        let pixelRect = CGRect(
            x: rect.minX * pixelScale,
            y: rect.minY * pixelScale,
            width: rect.width * pixelScale,
            height: rect.height * pixelScale
        )
        let drawRect: CGRect
        if let measured = measuredWhitePageRect(baseCG) {
            drawRect = CGRect(
                x: measured.minX,
                y: CGFloat(pixelHeight) - measured.maxY - 1,
                width: measured.width,
                height: measured.height
            )
            log("PDF composite measuredRect=\(Int(drawRect.minX)),\(Int(drawRect.minY)) \(Int(drawRect.width))x\(Int(drawRect.height))")
        } else {
            drawRect = pixelRect
        }
        context.draw(thumbCG, in: drawRect)
        guard let outputCG = context.makeImage() else { return data }
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else { return data }
        CGImageDestinationAddImage(destination, outputCG, nil)
        guard CGImageDestinationFinalize(destination) else { return data }
        return mutable as Data
    }

    private static func measuredWhitePageRect(_ image: CGImage) -> CGRect? {
        guard let provider = image.dataProvider, let data = provider.data else { return nil }
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let stride = image.bytesPerRow
        let width = image.width
        let height = image.height
        func isWhite(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, x < width, y >= 0, y < height else { return false }
            let offset = y * stride + x * 4
            return bytes[offset] > 250 && bytes[offset + 1] > 250 && bytes[offset + 2] > 250
        }
        func whiteExtent(mid: Int, horizontal: Bool) -> (Int, Int)? {
            let limit = horizontal ? width : height
            var first: Int?
            var last: Int?
            var gap = 0
            for position in 0..<limit {
                let white = horizontal ? isWhite(position, mid) : isWhite(mid, position)
                if white {
                    if first == nil { first = position }
                    last = position
                    gap = 0
                } else if first != nil {
                    gap += 1
                    if gap > 40 { break }
                }
            }
            guard let first, let last else { return nil }
            return (first, last)
        }
        guard let xExtent = whiteExtent(mid: height / 2, horizontal: true),
              let yExtent = whiteExtent(mid: width / 2, horizontal: false)
        else { return nil }
        return CGRect(
            x: CGFloat(xExtent.0),
            y: CGFloat(yExtent.0),
            width: CGFloat(xExtent.1 - xExtent.0 + 1),
            height: CGFloat(yExtent.1 - yExtent.0 + 1)
        )
    }

    private static func makeWindow<V: View>(size: NSSize, rootView: V, appearanceName: NSAppearance.Name = .darkAqua) -> (window: NSWindow, hosting: NSHostingView<V>) {
        let rect = NSRect(x: -10000, y: -10000, width: size.width, height: size.height)
        let window = NSWindow(contentRect: rect, styleMask: [], backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearanceName)
        window.collectionBehavior = [.ignoresCycle]
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.setFrame(rect, display: true)
        return (window, hosting)
    }

    private static func fixFrame(_ window: NSWindow, size: NSSize) {
        window.contentMinSize = .zero
        window.contentMaxSize = NSSize(width: 100000, height: 100000)
        window.setFrame(NSRect(x: -10000, y: -10000, width: size.width, height: size.height), display: true)
    }

    private static func presentOnScreen(_ window: NSWindow, size: NSSize) {
        guard let screen = NSScreen.main else { return }
        window.setFrame(NSRect(x: screen.frame.minX + 20, y: screen.frame.minY + 20, width: size.width, height: size.height), display: true)
        log("WINDOW presentedOnScreenFrame screen=\(Int(screen.frame.width))x\(Int(screen.frame.height)) scale=\(window.backingScaleFactor)")
    }

    private static func pump(seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    @discardableResult
    private static func pump(until timeout: Double, condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    private static func writePNG(name: String, out: URL, hosting: NSView, window: NSWindow) throws -> URL {
        let bounds = NSRect(origin: .zero, size: window.contentView?.bounds.size ?? hosting.bounds.size)
        let data = try pngData(from: hosting, bounds: bounds)
        let url = out.appendingPathComponent("\(name).png")
        try data.write(to: url)
        log("PNG \(name) points=\(Int(bounds.width))x\(Int(bounds.height)) backing=\(window.backingScaleFactor)")
        return url
    }

    private static func pngData(from view: NSView, bounds: NSRect) throws -> Data {
        if view.wantsLayer {
            view.layer?.contentsScale = 2
        }
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            let wide = rep.pixelsWide
            let high = rep.pixelsHigh
            log("CAPTURE cacheDisplay pixels=\(wide)x\(high) size=\(Int(rep.size.width))x\(Int(rep.size.height))")
            if let data = rep.representation(using: .png, properties: [:]) {
                return data
            }
        }
        throw Failure(message: "Could not capture bitmap for bounds \(bounds.width)x\(bounds.height).")
    }

    private static func controlFrames(in hosting: NSView) -> [(view: NSView, frame: NSRect)] {
        var output: [(view: NSView, frame: NSRect)] = []
        func walk(_ view: NSView) {
            let frame = view.convert(view.bounds, to: hosting)
            if frame.height >= 20, frame.height <= 40, frame.width >= 20, frame.width <= 260 {
                output.append((view, frame))
            }
            for subview in view.subviews {
                walk(subview)
            }
        }
        walk(hosting)
        return output
    }

    private static func logFrames(_ hosting: NSView, label: String) {
        for entry in controlFrames(in: hosting) {
            let frame = entry.frame
            log("FRAME \(label) \(type(of: entry.view)) x=\(Int(frame.minX)) y=\(Int(frame.minY)) w=\(Int(frame.width)) h=\(Int(frame.height)) maxX=\(Int(frame.maxX))")
        }
    }

    private static func findPDFView(in view: NSView) -> PDFView? {
        if let pdf = view as? PDFView { return pdf }
        for subview in view.subviews {
            if let pdf = findPDFView(in: subview) { return pdf }
        }
        return nil
    }
}
