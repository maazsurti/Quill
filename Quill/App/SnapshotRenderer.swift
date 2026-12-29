import AVFoundation
import AppKit
import CodeEditSourceEditor
import CoreMedia
import Darwin
import Foundation
import LanguageServerProtocol
import PDFKit
import QuillLanguageServer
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
        "welcome-wide",
        "welcome-18pt",
        "finder-collapsed",
        "finder-results",
        "finder-nomatch",
        "finder-dark",
        "pdf-toolbar",
        "settings-appearance",
        "settings-general",
        "settings-editor",
        "settings-source-control",
        "settings-shortcuts",
        "settings-acknowledgements",
        "settings-accounts",
        "accounts-key-sheet",
        "new-project-step1",
        "new-project-step2",
        "signing-sheet",
        "edit-scheme",
        "new-scheme",
        "manage-schemes",
        "add-package",
        "simulators-list",
        "simulator-create",
        "asset-catalog",
        "image-preview",
        "video-preview",
        "diff-detail",
        "finder-over-diff",
        "finder-over-diff-expanded",
        "inspector-file",
        "inspector-symbols",
        "inspector-symbols-empty",
        "inspector-references",
        "inspector-references-search",
        "console-view",
        "terminal-pane",
        "changes-pane",
        "changes-pane-typed",
        "history-pane",
        "scheme-picker",
        "destination-picker",
        "running-processes",
        "load-error-workspace",
        "settings-general-18pt",
        "edit-scheme-18pt",
        "simulators-18pt",
        "asset-catalog-18pt",
        "changes-pane-18pt",
        "issues-sidebar",
        "issue-panel",
        "issue-panel-warning",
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
            return try captureWelcome(name: name, out: out, size: NSSize(width: WelcomeView.minimumWidth, height: 460), expanded: false, chrome18: false)
        case "welcome-expanded":
            return try captureWelcome(name: name, out: out, size: NSSize(width: WelcomeView.minimumWidth, height: 460), expanded: true, chrome18: false)
        case "welcome-minimum":
            return try captureWelcome(name: name, out: out, size: NSSize(width: WelcomeView.minimumWidth, height: WelcomeView.minimumHeight), expanded: false, chrome18: false)
        case "welcome-wide":
            return try captureWelcome(name: name, out: out, size: NSSize(width: 1200, height: 460), expanded: false, chrome18: false)
        case "welcome-18pt":
            return try captureWelcome(name: name, out: out, size: NSSize(width: WelcomeView.minimumWidth, height: 460), expanded: false, chrome18: true)
        case "finder-collapsed":
            return try captureFinder(name: name, out: out, query: "")
        case "finder-results":
            return try captureFinder(name: name, out: out, query: "AddAddress")
        case "finder-nomatch":
            return try captureFinder(name: name, out: out, query: "zzzzqqqq")
        case "pdf-toolbar":
            return try capturePDF(name: name, out: out)
        case "finder-dark":
            return try captureFinder(name: name, out: out, query: "AddAddress", dark: true)
        case "settings-appearance":
            return try captureSettings(name: name, out: out, pane: .appearance)
        case "settings-general":
            return try captureSettings(name: name, out: out, pane: .general)
        case "settings-editor":
            return try captureSettings(name: name, out: out, pane: .editor)
        case "settings-source-control":
            return try captureSettings(name: name, out: out, pane: .sourceControl)
        case "settings-shortcuts":
            return try captureSettings(name: name, out: out, pane: .keyboardShortcuts)
        case "settings-acknowledgements":
            return try captureSettings(name: name, out: out, pane: .acknowledgements)
        case "settings-accounts":
            return try captureSettings(name: name, out: out, pane: .accounts)
        case "accounts-key-sheet":
            return try captureAccountsKeySheet(name: name, out: out)
        case "new-project-step1":
            return try captureNewProject(name: name, out: out, step: 1)
        case "new-project-step2":
            return try captureNewProject(name: name, out: out, step: 2)
        case "signing-sheet":
            return try captureSigning(name: name, out: out)
        case "edit-scheme":
            return try captureEditScheme(name: name, out: out, chrome18: false)
        case "new-scheme":
            return try captureNewScheme(name: name, out: out)
        case "manage-schemes":
            return try captureManageSchemes(name: name, out: out)
        case "add-package":
            return try captureAddPackage(name: name, out: out)
        case "simulators-list":
            return try captureSimulators(name: name, out: out, chrome18: false)
        case "simulator-create":
            return try captureSimulatorCreate(name: name, out: out)
        case "asset-catalog":
            return try captureAssetCatalog(name: name, out: out, chrome18: false)
        case "image-preview":
            return try captureImagePreview(name: name, out: out)
        case "video-preview":
            return try captureVideoPreview(name: name, out: out)
        case "diff-detail":
            return try captureDiffDetail(name: name, out: out)
        case "finder-over-diff":
            return try captureFinderOverDiff(name: name, out: out, expanded: false)
        case "finder-over-diff-expanded":
            return try captureFinderOverDiff(name: name, out: out, expanded: true)
        case "inspector-file":
            return try captureInspector(name: name, out: out, tab: .file, file: "git-repo/Sources/App.swift", search: false)
        case "inspector-symbols":
            return try captureInspector(name: name, out: out, tab: .symbols, file: "git-repo/Sources/App.swift", search: false)
        case "inspector-symbols-empty":
            return try captureInspector(name: name, out: out, tab: .symbols, file: "inspector/Empty.swift", search: false)
        case "inspector-references":
            return try captureInspector(name: name, out: out, tab: .references, file: "git-repo/Sources/App.swift", search: false)
        case "inspector-references-search":
            return try captureInspector(name: name, out: out, tab: .references, file: "git-repo/Sources/App.swift", search: true)
        case "console-view":
            return try captureConsole(name: name, out: out)
        case "terminal-pane":
            return try captureTerminal(name: name, out: out)
        case "changes-pane":
            return try captureGitChanges(name: name, out: out, typed: false, chrome18: false)
        case "changes-pane-typed":
            return try captureGitChanges(name: name, out: out, typed: true, chrome18: false)
        case "history-pane":
            return try captureGitHistory(name: name, out: out)
        case "scheme-picker":
            return try captureSchemePicker(name: name, out: out)
        case "destination-picker":
            return try captureDestinationPicker(name: name, out: out)
        case "running-processes":
            return try captureRunningProcesses(name: name, out: out)
        case "load-error-workspace":
            return try captureLoadError(name: name, out: out)
        case "settings-general-18pt":
            return try captureSettingsGeneral18(name: name, out: out)
        case "edit-scheme-18pt":
            return try captureEditScheme(name: name, out: out, chrome18: true)
        case "simulators-18pt":
            return try captureSimulators(name: name, out: out, chrome18: true)
        case "asset-catalog-18pt":
            return try captureAssetCatalog(name: name, out: out, chrome18: true)
        case "changes-pane-18pt":
            return try captureGitChanges(name: name, out: out, typed: false, chrome18: true)
        case "issues-sidebar":
            return try captureIssuesSidebar(name: name, out: out)
        case "issue-panel":
            let diagnostic = Diagnostic(
                line: 1,
                severity: .error,
                message: "Internal SourceKit error: error response (Request Failed): Loading the standard library failed"
            )
            return try captureIssuePanel(name: name, out: out, diagnostics: [diagnostic], actions: { _ in [] })
        case "issue-panel-warning":
            let id = UUID()
            let fileURL = URL(fileURLWithPath: "/private/tmp/quill-snapshot-fixtures/HeroSlide.swift")
            let warning = Diagnostic(
                id: id,
                fileURL: fileURL,
                line: 4,
                column: 1,
                severity: .warning,
                message: "Extension declares a conformance of imported type 'HeroSlide' to imported protocol 'SkeletonSampling'; this will not behave correctly if the owners of 'Logic' introduce this conformance in the future",
                target: "Logic"
            )
            let note = Diagnostic(
                fileURL: fileURL,
                line: 4,
                severity: .note,
                message: "add '@retroactive' to silence this warning",
                parentID: id,
                isFixIt: true
            )
            let action = ServerCodeAction(
                title: "Add '@retroactive' to silence this warning",
                isPreferred: true,
                edits: [
                    CodeActionEdit(
                        range: LSPRange(start: Position(line: 3, character: 0), end: Position(line: 3, character: 0)),
                        newText: ""
                    ),
                ]
            )
            return try captureIssuePanel(name: name, out: out, diagnostics: [warning, note], actions: { _ in [action] })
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

    private static func captureFinder(name: String, out: URL, query: String, dark: Bool = false) throws -> URL {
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
        let previousAppearance = NSApp.appearance
        defer {
            if dark {
                NSApp.appearance = previousAppearance
            }
        }
        if dark {
            NSApp.appearance = NSAppearance(named: .darkAqua)
            log("FINDER \(name) dark attempt NSApp.appearance set to darkAqua")
        }
        let view = FileFinderView(controller: controller, finder: model, maxHeight: 420, availableWidth: 700)
        let size = NSSize(width: 760, height: 520)
        let rooted: AnyView
        if dark {
            rooted = AnyView(
                view
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, .dark)
            )
        } else {
            rooted = AnyView(
                view
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .background(LinearGradient(colors: [Color(white: 0.94), Color(white: 0.84)], startPoint: .top, endPoint: .bottom))
                    .environment(\.colorScheme, .light)
            )
        }
        let hosted = makeWindow(size: size, rootView: rooted, appearanceName: dark ? .darkAqua : .aqua)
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

    private static var repoDirectory: URL {
        if let raw = ProcessInfo.processInfo.environment["QUILL_SNAPSHOT_REPO"], raw.isEmpty == false {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    }

    private static var gitRepositoryDirectory: URL {
        fixturesDirectory.appendingPathComponent("git-repo", isDirectory: true)
    }

    private static func repoController(label: String) -> WorkspaceController {
        let controller = WorkspaceController(projectURL: repoDirectory)
        log("\(label) container=\(controller.container?.name ?? "nil") root=\(controller.rootURL.path) schemes=\(controller.schemes.joined(separator: ",")) selected=\(controller.selectedScheme ?? "nil") loadError=\(controller.loadError ?? "nil") isLoadingProject=\(controller.isLoadingProject)")
        return controller
    }

    private static func gitController(label: String) -> WorkspaceController {
        let controller = WorkspaceController(projectURL: gitRepositoryDirectory)
        controller.repoRoot = gitRepositoryDirectory
        log("\(label) gitrepo container=\(controller.container?.name ?? "nil") root=\(controller.rootURL.path) repoRoot=\(gitRepositoryDirectory.path)")
        return controller
    }

    private static func setChrome18(label: String) -> () -> Void {
        let standard = UserDefaults.standard
        let old = standard.object(forKey: ChromeText.storageKey)
        standard.set(18.0, forKey: ChromeText.storageKey)
        log("\(label) chrome set=18 old=\(String(describing: old))")
        return {
            if let old {
                standard.set(old, forKey: ChromeText.storageKey)
            } else {
                standard.removeObject(forKey: ChromeText.storageKey)
            }
        }
    }

    private static func finishCapture(name: String, out: URL, hosting: NSView, window: NSWindow, size: NSSize) throws -> URL {
        fixFrame(window, size: size)
        pump(seconds: 0.3)
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        logFrames(hosting, label: name)
        return try writePNG(name: name, out: out, hosting: hosting, window: window)
    }

    private static func captureSimple<V: View>(name: String, out: URL, size: NSSize, rootView: V, pumpSeconds: Double) throws -> URL {
        let hosted = makeWindow(size: size, rootView: rootView)
        defer { hosted.window.close() }
        pump(seconds: pumpSeconds)
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureSettings(name: String, out: URL, pane: SettingsPane) throws -> URL {
        let size = NSSize(width: 900, height: 600)
        switch pane {
        case .appearance:
            return try captureSimple(name: name, out: out, size: size, rootView: AppearanceSettingsView().frame(width: size.width, height: size.height), pumpSeconds: 1.0)
        case .general:
            return try captureSimple(name: name, out: out, size: size, rootView: GeneralSettingsView().frame(width: size.width, height: size.height), pumpSeconds: 1.0)
        case .editor:
            return try captureSimple(name: name, out: out, size: size, rootView: EditorSettingsView().frame(width: size.width, height: size.height), pumpSeconds: 1.0)
        case .sourceControl:
            return try captureSimple(name: name, out: out, size: size, rootView: SourceControlSettingsView().frame(width: size.width, height: size.height), pumpSeconds: 1.0)
        case .accounts:
            log("\(name) accounts noticesProjects=\(ThirdPartyNotices.projects.count)")
            return try captureSimple(name: name, out: out, size: size, rootView: AccountsSettingsView().frame(width: size.width, height: size.height), pumpSeconds: 3.0)
        case .keyboardShortcuts:
            return try captureSimple(name: name, out: out, size: size, rootView: ShortcutsSettingsView().environment(ShortcutStore()).frame(width: size.width, height: size.height), pumpSeconds: 1.2)
        case .acknowledgements:
            log("\(name) acknowledgements projects=\(ThirdPartyNotices.projects.count) names=\(ThirdPartyNotices.projects.prefix(5).map(\.name).joined(separator: ","))")
            return try captureSimple(name: name, out: out, size: size, rootView: AcknowledgementsSettingsView().frame(width: size.width, height: size.height), pumpSeconds: 1.2)
        }
    }

    private static func captureSettingsGeneral18(name: String, out: URL) throws -> URL {
        let restore = setChrome18(label: name)
        defer { restore() }
        let size = NSSize(width: 900, height: 600)
        return try captureSimple(name: name, out: out, size: size, rootView: GeneralSettingsView().frame(width: size.width, height: size.height), pumpSeconds: 1.0)
    }

    private static func captureAccountsKeySheet(name: String, out: URL) throws -> URL {
        let size = NSSize(width: 700, height: 620)
        let view = AppStoreConnectKeySheet(store: AppStoreConnectKeyStore.shared, key: nil) {}
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.2)
    }

    private static func captureNewProject(name: String, out: URL, step: Int) throws -> URL {
        let size = NSSize(width: 800, height: 560)
        let view = NewProjectSheet(onCreate: { _ in }, initialStep: step)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 2.0)
    }

    private static func captureSigning(name: String, out: URL) throws -> URL {
        let controller = repoController(label: name)
        let model = SigningModel(container: controller.container, projectURL: repoDirectory)
        let size = NSSize(width: 980, height: 620)
        let hosted = makeWindow(size: size, rootView: SigningView(model: model).frame(width: size.width, height: size.height))
        defer { hosted.window.close() }
        let resolved = pump(until: 180) { model.isLoading == false }
        pump(seconds: 0.8)
        log("SIGNING \(name) resolved=\(resolved) loading=\(model.isLoading) targets=\(model.info.targets.map(\.name).joined(separator: ",")) selected=\(model.selectedTarget?.name ?? "nil") config=\(model.selectedConfiguration ?? "nil") identities=\(model.identities.count) profiles=\(model.profiles.count) teams=\(model.teams.count) readOnly=\(model.readOnlyNote ?? "nil") visibleRows=\(model.isLoading ? "loadingGate" : "resolved")")
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureEditScheme(name: String, out: URL, chrome18: Bool) throws -> URL {
        var restore: (() -> Void)?
        if chrome18 {
            restore = setChrome18(label: name)
        }
        defer { restore?() }
        let controller = repoController(label: name)
        var schemeName = controller.schemes.first ?? "Quill"
        if let container = controller.container, let disk = SchemeFileService.diskSchemeFiles(for: container).first {
            schemeName = disk.name
        }
        log("EDITSCHEME \(name) scheme=\(schemeName) chrome18=\(chrome18)")
        let size = NSSize(width: 960, height: 620)
        return try captureSimple(name: name, out: out, size: size, rootView: EditSchemeSheet(controller: controller, schemeName: schemeName).background(Color(nsColor: .windowBackgroundColor)), pumpSeconds: 2.0)
    }

    private static func captureNewScheme(name: String, out: URL) throws -> URL {
        let controller = repoController(label: name)
        log("NEWSCHEME \(name) container=\(controller.container?.name ?? "nil")")
        let size = NSSize(width: 600, height: 340)
        let view = NewSchemeSheet(controller: controller)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.5)
    }

    private static func captureManageSchemes(name: String, out: URL) throws -> URL {
        let controller = repoController(label: name)
        log("MANAGE \(name) controllerSchemes=\(controller.schemes.joined(separator: ","))")
        let size = NSSize(width: 840, height: 520)
        let view = ManageSchemesSheet(controller: controller)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.5)
    }

    private static func captureAddPackage(name: String, out: URL) throws -> URL {
        let controller = repoController(label: name)
        var targets: [PackageTarget] = []
        if let container = controller.container {
            targets = PackageDependencyLoader.packageTargets(container: container)
        }
        if targets.isEmpty {
            targets = [PackageTarget(name: "Quill", projectURL: repoDirectory.appendingPathComponent("Quill.xcodeproj"))]
        }
        log("ADDPACKAGE \(name) targets=\(targets.count) names=\(targets.map(\.name).joined(separator: ","))")
        let size = NSSize(width: 640, height: 560)
        let view = AddPackageSheetView(controller: controller, sheet: AddPackageSheet(targets: targets))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.5)
    }

    private static func captureSimulators(name: String, out: URL, chrome18: Bool) throws -> URL {
        var restore: (() -> Void)?
        if chrome18 {
            restore = setChrome18(label: name)
        }
        defer { restore?() }
        let size = NSSize(width: 960, height: 600)
        let hosted = makeWindow(size: size, rootView: SimulatorsView().frame(width: size.width, height: size.height))
        defer { hosted.window.close() }
        pump(seconds: 25)
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureSimulatorCreate(name: String, out: URL) throws -> URL {
        let deviceTypes = [
            SimulatorDeviceType(identifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-16", name: "iPhone 16", productFamily: "iPhone", bundlePath: ""),
            SimulatorDeviceType(identifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro", name: "iPhone 16 Pro", productFamily: "iPhone", bundlePath: ""),
            SimulatorDeviceType(identifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro-Max", name: "iPhone 16 Pro Max", productFamily: "iPhone", bundlePath: ""),
            SimulatorDeviceType(identifier: "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11", name: "iPad Pro 11-inch (M4)", productFamily: "iPad", bundlePath: ""),
        ]
        let runtimes = [
            SimulatorRuntime(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-26-0", name: "iOS 26.0", version: "26.0", buildVersion: "23A341", platform: "iOS", isAvailable: true, supportedDeviceTypes: deviceTypes.map(\.identifier))
        ]
        let catalog = SimulatorCatalog(devices: [], deviceTypes: deviceTypes, runtimes: runtimes)
        log("SIMCREATE \(name) catalogDevices=\(catalog.devices.count) types=\(catalog.deviceTypes.count) runtimes=\(catalog.runtimes.count) platforms=\(catalog.platforms.joined(separator: ","))")
        let size = NSSize(width: 820, height: 520)
        let view = NewSimulatorSheet(catalog: catalog) { _, _, _ in }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.5)
    }

    private static func captureAssetCatalog(name: String, out: URL, chrome18: Bool) throws -> URL {
        var restore: (() -> Void)?
        if chrome18 {
            restore = setChrome18(label: name)
        }
        defer { restore?() }
        let url = fixturesDirectory.appendingPathComponent("assets/Assets.xcassets", isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Failure(message: "Missing asset catalog fixture at \(url.path).")
        }
        let size = NSSize(width: 1100, height: 700)
        return try captureSimple(name: name, out: out, size: size, rootView: AssetCatalogView(url: url).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)), pumpSeconds: 3.0)
    }

    private static func captureImagePreview(name: String, out: URL) throws -> URL {
        let url = fixturesDirectory.appendingPathComponent("media/sample.png")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Failure(message: "Missing image fixture at \(url.path).")
        }
        let size = NSSize(width: 900, height: 640)
        return try captureSimple(name: name, out: out, size: size, rootView: ImagePreviewView(url: url).frame(width: size.width, height: size.height), pumpSeconds: 2.5)
    }

    private static func captureVideoPreview(name: String, out: URL) throws -> URL {
        let url = fixturesDirectory.appendingPathComponent("media/sample.mp4")
        let exists = FileManager.default.fileExists(atPath: url.path)
        log("VIDEO \(name) exists=\(exists) path=\(url.path)")
        if exists == false {
            log("VIDEO \(name) BLOCKED-TOOLING missing mp4 fixture")
        }
        let size = NSSize(width: 900, height: 640)
        let hosted = makeWindow(size: size, rootView: VideoPreviewView(url: url).frame(width: size.width, height: size.height))
        defer { hosted.window.close() }
        pump(seconds: 3.5)
        fixFrame(hosted.window, size: size)
        pump(seconds: 0.3)
        hosted.window.layoutIfNeeded()
        hosted.hosting.layoutSubtreeIfNeeded()
        logFrames(hosted.hosting, label: name)
        let bounds = NSRect(origin: .zero, size: hosted.window.contentView?.bounds.size ?? hosted.hosting.bounds.size)
        var data = try pngData(from: hosted.hosting, bounds: bounds)
        if exists {
            data = compositeVideoFrame(url: url, hosting: hosted.hosting, bounds: bounds, data: data)
        }
        let pngURL = out.appendingPathComponent("\(name).png")
        try data.write(to: pngURL)
        log("PNG \(name) points=\(Int(bounds.width))x\(Int(bounds.height)) backing=\(hosted.window.backingScaleFactor)")
        return pngURL
    }

    private static func findAVPlayerView(in view: NSView) -> NSView? {
        if String(describing: type(of: view)) == "AVPlayerView" { return view }
        for subview in view.subviews {
            if let found = findAVPlayerView(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func compositeVideoFrame(url: URL, hosting: NSView, bounds: NSRect, data: Data) -> Data {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let time = CMTime(seconds: 0.5, preferredTimescale: 600)
        guard let frame = try? generator.copyCGImage(at: time, actualTime: nil),
              let player = findAVPlayerView(in: hosting),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let baseCG = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            log("VIDEO composite skipped generatorOrPlayerUnavailable")
            return data
        }
        let playerRect = player.convert(player.bounds, to: hosting)
        let scale = CGFloat(baseCG.width) / bounds.width
        let frameSize = NSSize(width: CGFloat(frame.width), height: CGFloat(frame.height))
        let fit = AVMakeRect(aspectRatio: frameSize, insideRect: playerRect)
        let pixelRect = CGRect(
            x: fit.minX * scale,
            y: CGFloat(baseCG.height) - fit.maxY * scale,
            width: fit.width * scale,
            height: fit.height * scale
        )
        log("VIDEO composite frame=\(frame.width)x\(frame.height) playerRect=\(Int(playerRect.minX)),\(Int(playerRect.minY)) \(Int(playerRect.width))x\(Int(playerRect.height)) fitPx=\(Int(pixelRect.minX)),\(Int(pixelRect.minY)) \(Int(pixelRect.width))x\(Int(pixelRect.height))")
        guard let context = CGContext(
            data: nil,
            width: baseCG.width,
            height: baseCG.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return data }
        context.draw(baseCG, in: CGRect(x: 0, y: 0, width: baseCG.width, height: baseCG.height))
        context.draw(frame, in: pixelRect)
        guard let outputCG = context.makeImage() else { return data }
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else { return data }
        CGImageDestinationAddImage(destination, outputCG, nil)
        guard CGImageDestinationFinalize(destination) else { return data }
        return mutable as Data
    }

    private static func captureDiffDetail(name: String, out: URL) throws -> URL {
        let size = NSSize(width: 1000, height: 640)
        let view = DiffDetailView(repo: gitRepositoryDirectory, selection: .workingTree(path: "Sources/App.swift")).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 3.0)
    }

    private static func captureFinderOverDiff(name: String, out: URL, expanded: Bool) throws -> URL {
        let container = XcodeContainer(kind: .swiftPackage, url: gitRepositoryDirectory)
        let controller = WorkspaceController(projectURL: gitRepositoryDirectory, container: container)
        controller.repoRoot = gitRepositoryDirectory
        controller.sidebarTab = .changes
        controller.changesSelection = .workingTree(path: "Sources/App.swift")
        controller.isConsoleVisible = true
        log("FINDEROVERDIFF \(name) before loading=\(controller.isLoadingProject) diff=\(String(describing: controller.currentDiffSelection)) repo=\(controller.repoRoot?.path ?? "nil")")
        let size = NSSize(width: 1100, height: 700)
        let hosted = makeWindow(size: size, rootView: DetailView(controller: controller).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        defer { hosted.window.close() }
        pump(seconds: 3.0)
        controller.openFinder()
        let presented = pump(until: 10) { controller.isFinderPresented && controller.finder != nil && controller.finder?.isIndexing == false }
        log("FINDEROVERDIFF \(name) presented=\(presented) isPresented=\(controller.isFinderPresented) indexing=\(controller.finder?.isIndexing ?? true) results=\(controller.finder?.results.count ?? -1)")
        if presented == false {
            throw Failure(message: "Finder did not present over diff.")
        }
        if expanded {
            controller.finder?.query = "App"
            let flag = Flag()
            if let finder = controller.finder {
                Task { @MainActor in
                    await finder.waitForSearch()
                    flag.done = true
                }
            }
            let settled = pump(until: 10) { flag.done }
            pump(seconds: 0.3)
            log("FINDEROVERDIFF \(name) expanded settled=\(settled) results=\(controller.finder?.results.count ?? -1) names=\(controller.finder?.results.prefix(6).map(\.file.name).joined(separator: ",") ?? "nil")")
            if settled == false {
                throw Failure(message: "Finder search over diff timed out.")
            }
        }
        pump(seconds: 0.6)
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureInspector(name: String, out: URL, tab: WorkspaceController.InspectorTab, file: String, search: Bool) throws -> URL {
        let controller = gitController(label: name)
        let url = fixturesDirectory.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Failure(message: "Missing inspector fixture at \(url.path).")
        }
        controller.inspectorTab = tab
        controller.openDocument(at: url)
        if search, let document = controller.activeDocument {
            controller.findReferences(document: document, position: Position(line: 1, character: 10), symbol: "SnapshotApp")
        }
        log("INSPECTOR \(name) beforeHosting tab=\(tab.title) active=\(controller.activeDocument?.url.lastPathComponent ?? "nil") readable=\(controller.activeDocument?.isReadable ?? false) phase=\(controller.references.phase) symbolsState=\(controller.symbolOutline.state) symbols=\(controller.symbolOutline.items.count)")
        let size = NSSize(width: 380, height: 660)
        let hosted = makeWindow(size: size, rootView: InspectorPane(controller: controller).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        defer { hosted.window.close() }
        if tab == .symbols {
            let loaded = pump(until: 25) { controller.symbolOutline.state == .loaded }
            log("INSPECTOR \(name) symbolsLoaded=\(loaded) state=\(controller.symbolOutline.state) items=\(controller.symbolOutline.items.count) names=\(controller.symbolOutline.items.prefix(6).map(\.name).joined(separator: ","))")
        } else if search {
            let settled = pump(until: 25) { controller.references.phase != .loading }
            pump(seconds: 0.6)
            log("INSPECTOR \(name) refsSettled=\(settled) phase=\(controller.references.phase) count=\(controller.references.count) symbol=\(controller.references.symbol)")
        } else {
            pump(seconds: 2.5)
        }
        log("INSPECTOR \(name) final sections=\(controller.inspector.sections(controller: controller).count) gitStatus=\(controller.inspector.gitStatus) targets=\(controller.inspector.targets.map(\.name).joined(separator: ","))")
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureConsole(name: String, out: URL) throws -> URL {
        let controller = gitController(label: name)
        controller.logLines = [
            LogLine(text: "2026-01-01 10:00:00.001 I [101:1a] [Quill] Build started for SnapshotApp", source: .app),
            LogLine(text: "2026-01-01 10:00:00.120 Db [101:1a] [Quill] Compiling App.swift", source: .app),
            LogLine(text: "2026-01-01 10:00:01.240 E [101:1a] [Quill] error: linker command failed with exit code 1", source: .app),
            LogLine(text: "2026-01-01 10:00:01.900 F [101:1a] [Quill] Fatal error: snapshot fault line", source: .app),
            LogLine(text: "warning: snapshot warning plain line", source: .app),
            LogLine(text: "[Matetattal Riders][BOOT] Boot decision: main root (stored session) (MatetattalRiders/AppLaunchRouting.swift:27)", source: .app),
            LogLine(text: "FCM token sync skipped", source: .app),
            LogLine(text: "2026-01-01 18:29:58.631 I [101:1a] [PrototypeTools:domain] Not observing PTDefaults on customer install.", source: .app),
            LogLine(text: "[Location][location] Location update failed: The operation couldn't be completed. (kCLErrorDomain error 0.)", source: .app),
            LogLine(text: "objc[61657]: Class UIAccessibilityLoaderWebShared is implemented in both /private/var/run/com.apple.security.cryptexd/mnt/com.apple.iPhoneOS.SimulatorRuntime-v24.3.64.0.NvpAbh/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.3.simruntime/Contents/Resources/RuntimeRoot/System/Library/AccessibilityBundles/WebCore.axbundle/WebCore (0x109970310) and /private/var/run/com.apple.security.cryptexd/mnt/com.apple.iPhoneOS.SimulatorRuntime-v24.3.64.0.NvpAbh/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.3.simruntime/Contents/Resources/RuntimeRoot/System/Library/AccessibilityBundles/WebKit.axbundle/WebKit (0x109904398). This may cause spurious casting failures and mysterious crashes.", source: .app),
            LogLine(text: "FCM registration token: dZvMLZJmbEWLg4WQZrvULu:APA91bG3A6_2UC6Wi8PFZb_epyLf6cc9d79rU0sFbe00JG1aiOC3olw32vdeU6Cjg7TRFJXf_cVro3g-o8QtSxuxH8KDQy2YKqfQO_jMmoUWNeVSIYuD4e0", source: .app),
            LogLine(text: "Plain default output line from a build tool", source: .app),
            LogLine(text: "system log line rendered secondary", source: .system),
        ]
        log("CONSOLE \(name) lines=\(controller.logLines.count) levels=\(controller.logLines.map { "\($0.level)" }.joined(separator: ","))")
        let size = NSSize(width: 960, height: 440)
        let view = ConsoleView(controller: controller, autoScroll: Binding<Bool>.constant(true)).frame(width: size.width, height: size.height).background(Color(nsColor: .textBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.5)
    }

    private static func captureTerminal(name: String, out: URL) throws -> URL {
        let session = TerminalSession()
        session.start(in: gitRepositoryDirectory)
        defer { session.terminate() }
        let size = NSSize(width: 960, height: 480)
        let view = TerminalPane(session: session).frame(width: size.width, height: size.height)
        let url = try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 3.5)
        log("TERMINAL \(name) running=\(session.isRunning) exited=\(session.hasExited) exitCode=\(String(describing: session.exitCode))")
        return url
    }

    private static func findTextView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        for subview in view.subviews {
            if let found = findTextView(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func captureGitChanges(name: String, out: URL, typed: Bool, chrome18: Bool) throws -> URL {
        var restore: (() -> Void)?
        if chrome18 {
            restore = setChrome18(label: name)
        }
        defer { restore?() }
        let size = NSSize(width: 380, height: 680)
        let hosted = makeWindow(size: size, rootView: GitChangesPane(repo: gitRepositoryDirectory, selection: Binding<DiffSelection?>.constant(nil)).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        defer { hosted.window.close() }
        pump(seconds: 3.0)
        if typed {
            if let textView = findTextView(in: hosted.hosting) {
                textView.string = "Snapshot typed commit message"
                textView.delegate?.textDidChange?(Notification(name: Notification.Name("NSTextViewDidChangeNotification"), object: textView))
                log("CHANGES \(name) typedTextView found text=\(textView.string)")
            } else {
                log("CHANGES \(name) typedTextView NOT FOUND")
            }
            pump(seconds: 0.8)
        }
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureGitHistory(name: String, out: URL) throws -> URL {
        let size = NSSize(width: 380, height: 680)
        let hosted = makeWindow(size: size, rootView: GitHistoryPane(repo: gitRepositoryDirectory, selection: Binding<DiffSelection?>.constant(nil)).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        defer { hosted.window.close() }
        pump(seconds: 3.0)
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureSchemePicker(name: String, out: URL) throws -> URL {
        let controller = repoController(label: name)
        if controller.schemes.isEmpty {
            controller.schemes = ["Quill", "QuillE2E", "quillctl"]
        }
        if controller.selectedScheme == nil {
            controller.selectedScheme = controller.schemes.first
        }
        log("SCHEMEPICKER \(name) schemes=\(controller.schemes.joined(separator: ",")) selected=\(controller.selectedScheme ?? "nil") hidden=\(controller.hiddenSchemes.sorted().joined(separator: ","))")
        let size = NSSize(width: 440, height: 560)
        let view = SchemePickerPopover(controller: controller, isPresented: Binding<Bool>.constant(true))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.2)
    }

    private static func captureDestinationPicker(name: String, out: URL) throws -> URL {
        let controller = repoController(label: name)
        if controller.destinations.isEmpty {
            controller.destinations = [
                Destination(id: "snapshot-mac", name: "My Mac", kind: .macOS, platform: .macOS, osVersion: "", isBooted: true),
                Destination(id: "snapshot-iphone16", name: "iPhone 16", kind: .simulator, platform: .iOS, osVersion: "26.0", isBooted: true),
                Destination(id: "snapshot-iphone16pro", name: "iPhone 16 Pro", kind: .simulator, platform: .iOS, osVersion: "26.0", isBooted: false),
                Destination(id: "snapshot-ipad", name: "iPad Pro 11-inch (M4)", kind: .simulator, platform: .iOS, osVersion: "26.0", isBooted: false),
            ]
            controller.selectedDestination = controller.destinations[1]
        }
        log("DESTPICKER \(name) destinations=\(controller.destinations.map(\.name).joined(separator: ",")) selected=\(controller.selectedDestination?.name ?? "nil")")
        let size = NSSize(width: 440, height: 560)
        let view = DestinationPickerPopover(controller: controller, isPresented: Binding<Bool>.constant(true))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.2)
    }

    private static func captureRunningProcesses(name: String, out: URL) throws -> URL {
        let iconURL = fixturesDirectory
            .appendingPathComponent("assets", isDirectory: true)
            .appendingPathComponent("Assets.xcassets", isDirectory: true)
            .appendingPathComponent("AppIcon.appiconset", isDirectory: true)
            .appendingPathComponent("AppIcon-1024.png")
        let appIcon = NSImage(contentsOf: iconURL)
        let items = [
            RunningProcessItem(id: UUID(), name: "AlOmara", destinationName: "iPhone 18 Pro", appIcon: appIcon),
            RunningProcessItem(id: UUID(), name: "Quill", destinationName: "My Mac", appIcon: appIcon),
        ]
        log("RUNNINGPROCESSES \(name) rows=\(items.count) icon=\(appIcon != nil)")
        let size = NSSize(width: 140, height: 72)
        let view = RunningProcessesPopover(items: items, onClose: { _ in })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(Color(nsColor: .windowBackgroundColor))
        return try captureSimple(name: name, out: out, size: size, rootView: view, pumpSeconds: 1.0)
    }

    private static func captureIssuesSidebar(name: String, out: URL) throws -> URL {
        let controller = WorkspaceController(projectURL: fixturesDirectory.appendingPathComponent("AlOmara", isDirectory: true))
        let flag = Flag()
        Task { @MainActor in
            await controller.load()
            flag.done = true
        }
        let settled = pump(until: 30) { controller.hasDiagnosticsVerdict || flag.done }
        pump(seconds: 0.4)
        log("ISSUESSIDEBAR \(name) settled=\(settled) done=\(flag.done) loading=\(controller.isLoadingProject) verdict=\(controller.hasDiagnosticsVerdict)")
        controller.selectedScheme = "AlOmara"
        controller.schemeKinds["AlOmara"] = .application(.iOS)

        let fileURL = fixturesDirectory.appendingPathComponent("HeroSlide.swift")
        let messages = [
            "Extension declares a conformance of imported type 'HeroSlide' to imported protocol 'SkeletonSampling'; this will not behave correctly if the owners of 'Logic' introduce this conformance in the future",
            "Extension declares a conformance of imported type 'HeroSlide' to imported protocol 'CatalogCategory'; this will not behave correctly if the owners of 'Logic' introduce this conformance in the future",
            "Extension declares a conformance of imported type 'HeroSlide' to imported protocol 'CatalogBrand'; this will not behave correctly if the owners of 'Logic' introduce this conformance in the future",
            "Extension declares a conformance of imported type 'HeroSlide' to imported protocol 'PromoTile'; this will not behave correctly if the owners of 'Logic' introduce this conformance in the future",
        ]
        var diagnostics: [Diagnostic] = []
        for (line, message) in zip([4, 21, 34, 53], messages) {
            let warning = Diagnostic(
                fileURL: fileURL,
                line: line,
                severity: .warning,
                message: message,
                target: "SourceKit"
            )
            let note = Diagnostic(
                fileURL: fileURL,
                line: line,
                severity: .note,
                message: "add '@retroactive' to silence this warning",
                parentID: warning.id,
                isFixIt: true
            )
            diagnostics.append(warning)
            diagnostics.append(note)
        }
        controller.buildDiagnostics = diagnostics
        log("ISSUESSIDEBAR \(name) diagnostics=\(controller.diagnostics.count) warnings=\(diagnostics.filter { $0.severity == .warning }.count) notes=\(diagnostics.filter { $0.severity == .note }.count)")

        let previousAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppearance }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let size = NSSize(width: 260, height: 360)
        let view = IssuesPane(controller: controller, filter: .constant(IssueFilter()))
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
        let hosted = makeWindow(size: size, rootView: view, appearanceName: .darkAqua)
        defer { hosted.window.close() }
        pump(seconds: 1.0)
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureLoadError(name: String, out: URL) throws -> URL {
        let missing = fixturesDirectory.appendingPathComponent("missing/NoSuchProject.xcodeproj")
        let controller = WorkspaceController(projectURL: missing)
        let flag = Flag()
        Task { @MainActor in
            await controller.load()
            flag.done = true
        }
        let settled = pump(until: 30) { controller.loadError != nil || flag.done }
        pump(seconds: 0.8)
        log("LOADERROR \(name) settled=\(settled) done=\(flag.done) error=\(controller.loadError ?? "nil") loading=\(controller.isLoadingProject) container=\(controller.container?.name ?? "nil")")
        let size = NSSize(width: 1100, height: 700)
        let hosted = makeWindow(size: size, rootView: WorkspaceView(controller: controller).frame(width: size.width, height: size.height))
        defer { hosted.window.close() }
        pump(seconds: 2.0)
        return try finishCapture(name: name, out: out, hosting: hosted.hosting, window: hosted.window, size: size)
    }

    private static func captureIssuePanel(
        name: String,
        out: URL,
        diagnostics: [Diagnostic],
        actions: @escaping (Diagnostic) -> [ServerCodeAction]
    ) throws -> URL {
        let previousAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppearance }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let content = IssuePanelContentView(
            diagnostics: diagnostics,
            actions: actions,
            fix: { _ in },
            onSelect: { _ in },
            onEscape: {},
            onNavigate: { _ in },
            onTab: { _ in }
        )
        let size = NSSize(width: content.width, height: min(content.contentHeight, 420))
        let editorBackground = EditorTheme.quill(for: .dark).background
        let chrome = IssuePanelChromeView(
            frame: NSRect(origin: .zero, size: size),
            dark: true,
            editorBackground: editorBackground
        )
        chrome.setContent(content)
        let rect = NSRect(x: -10000, y: -10000, width: size.width, height: size.height)
        let window = NSWindow(contentRect: rect, styleMask: [], backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = editorBackground
        window.collectionBehavior = [.ignoresCycle]
        window.contentView = chrome
        defer { window.close() }
        pump(seconds: 0.4)
        window.setFrame(rect, display: true)
        window.layoutIfNeeded()
        chrome.layoutSubtreeIfNeeded()
        logActionRows(in: chrome)
        for row in content.issueRows {
            log("ISSUEPANEL row frame=\(Int(row.frame.minX)),\(Int(row.frame.minY)),\(Int(row.frame.width))x\(Int(row.frame.height)) message='\(row.diagnostic.message)'")
        }
        log("ISSUEPANEL size=\(Int(size.width))x\(Int(size.height)) contentWidth=\(Int(content.width)) contentHeight=\(Int(content.contentHeight))")
        return try writePNG(name: name, out: out, hosting: chrome, window: window)
    }

    private static func logActionRows(in view: NSView) {
        if let button = view as? NSButton, button.accessibilityIdentifier() == "issue.action.apply" {
            log("ISSUEPANEL action title='\(button.accessibilityLabel() ?? "")' frame=\(Int(button.frame.minX)),\(Int(button.frame.minY)),\(Int(button.frame.width))x\(Int(button.frame.height))")
        }
        for subview in view.subviews {
            logActionRows(in: subview)
        }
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
