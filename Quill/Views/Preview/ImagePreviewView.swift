
import AppKit
@preconcurrency import ImageIO
import PDFKit
import QuartzCore
import SwiftUI

struct ImagePreviewInfo: Equatable {
    var pixelWidth: Int
    var pixelHeight: Int
    var fileSize: Int64
    var frameCount: Int

    var footerText: String {
        var parts = ["\(pixelWidth) × \(pixelHeight)"]
        if frameCount > 1 {
            parts.append("\(frameCount) frames")
        }
        parts.append(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
        return parts.joined(separator: " · ")
    }
}

struct ImagePlaybackState: Equatable {
    var frameIndex: Int
    var frameCount: Int
    var isPlaying: Bool
}

private final class CanvasViewHolder {
    weak var view: ImageCanvasView?
}

struct ImagePreviewView: View {
    let url: URL

    @State private var info: ImagePreviewInfo?
    @State private var failed = false
    @State private var playback: ImagePlaybackState?
    @State private var canvasHolder = CanvasViewHolder()
    @State private var pointerInside = false
    @State private var barTimedOut = false
    @State private var hideToken = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ImageCanvasRepresentable(url: url, info: $info, failed: $failed, playback: $playback, canvasHolder: canvasHolder)
                if !failed && info == nil {
                    ProgressView()
                        .controlSize(.small)
                }
                if failed {
                    VStack(spacing: 6) {
                        Text("Can't Show Image")
                            .font(chrome.font(13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("Quill can't read this file.")
                            .font(chrome.font(11))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("imageViewer.emptyState")
                }
                if let playback, playback.frameCount > 1 {
                    GeometryReader { geo in
                        playbackBar(playback, width: min(360, max(220, geo.size.width - 24)))
                            .padding(.bottom, 12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("imageViewer")
            .onHover { inside in
                pointerInside = inside
                if inside { barTimedOut = false }
                hideToken += 1
            }
            .onChange(of: playback?.isPlaying) { _, _ in
                barTimedOut = false
                hideToken += 1
            }
            .task(id: hideToken) {
                guard let playback, playback.frameCount > 1, !pointerInside, playback.isPlaying, !barTimedOut else { return }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, !pointerInside, playback.isPlaying else { return }
                barTimedOut = true
            }

            if let info {
                Divider()
                HStack(spacing: 0) {
                    Text(info.footerText)
                        .font(chrome.font(11))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: chrome.height(22))
                .background(Color(nsColor: .windowBackgroundColor))
                .accessibilityIdentifier("imageViewer.info")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var barVisible: Bool {
        guard let playback, playback.frameCount > 1 else { return false }
        return pointerInside || !playback.isPlaying || !barTimedOut
    }

    @ViewBuilder
    private func playbackBar(_ playback: ImagePlaybackState, width: CGFloat) -> some View {
        let isPlaying = playback.isPlaying
        HStack(spacing: 8) {
            Button {
                canvasHolder.view?.togglePlay()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(chrome.font(13))
                    .frame(width: chrome.scaled(28), height: chrome.height(32))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("imageViewer.playPause")
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            Slider(
                value: Binding(
                    get: { Double(playback.frameIndex) },
                    set: { canvasHolder.view?.seek(toFrame: Int($0.rounded())) }
                ),
                in: 0...Double(max(playback.frameCount - 1, 0)),
                step: 1
            )
            .accessibilityIdentifier("imageViewer.scrubber")
            .accessibilityLabel("Frame")
            .accessibilityValue("\(playback.frameIndex + 1) of \(playback.frameCount)")
            Text("\(playback.frameCount) / \(playback.frameCount)")
                .hidden()
                .overlay(alignment: .trailing) {
                    Text("\(playback.frameIndex + 1) / \(playback.frameCount)")
                }
                .font(chrome.font(11))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: chrome.height(32))
        .glassEffect(.regular, in: .capsule)
        .opacity(barVisible ? 1 : 0)
        .allowsHitTesting(barVisible)
        .accessibilityHidden(!barVisible)
        .accessibilityIdentifier("imageViewer.playback")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: barVisible)
    }
}

private struct ImageCanvasRepresentable: NSViewRepresentable {
    let url: URL
    @Binding var info: ImagePreviewInfo?
    @Binding var failed: Bool
    @Binding var playback: ImagePlaybackState?
    let canvasHolder: CanvasViewHolder

    func makeCoordinator() -> Coordinator {
        Coordinator(info: $info, failed: $failed, playback: $playback)
    }

    func makeNSView(context: Context) -> ImageCanvasView {
        let view = ImageCanvasView()
        canvasHolder.view = view
        view.onInfo = { context.coordinator.info = $0 }
        view.onFailure = { context.coordinator.failed = true }
        view.onLoading = { context.coordinator.failed = false }
        view.onPlayback = { context.coordinator.playback = $0 }
        view.load(url: url)
        return view
    }

    func updateNSView(_ view: ImageCanvasView, context: Context) {
        canvasHolder.view = view
        view.onInfo = { context.coordinator.info = $0 }
        view.onFailure = { context.coordinator.failed = true }
        view.onLoading = { context.coordinator.failed = false }
        view.onPlayback = { context.coordinator.playback = $0 }
        if view.url != url {
            view.load(url: url)
        } else {
            view.reloadIfChanged()
        }
    }

    final class Coordinator {
        @Binding var info: ImagePreviewInfo?
        @Binding var failed: Bool
        @Binding var playback: ImagePlaybackState?

        init(info: Binding<ImagePreviewInfo?>, failed: Binding<Bool>, playback: Binding<ImagePlaybackState?>) {
            _info = info
            _failed = failed
            _playback = playback
        }
    }
}

final class ImageCanvasView: NSView {
    var onInfo: ((ImagePreviewInfo?) -> Void)?
    var onFailure: (() -> Void)?
    var onLoading: (() -> Void)?
    var onPlayback: ((ImagePlaybackState?) -> Void)?
    private var lastEmittedPlayback: ImagePlaybackState?

    private(set) var url: URL?
    private var content: Content?
    private var displaySize: CGSize = .zero
    private var frameCount = 1
    private var delays: [Double] = []
    private var loopCount = 0
    private var playsCompleted = 0
    private var frameIndex = 0
    private var frameCache: [Int: CGImage] = [:]
    private var decodeInFlight: Set<Int> = []
    private var decodedFromCurrentSource = 0
    private var recreatingSource = false
    private var generation = 0
    private var fileSize: Int64 = 0
    private var fileStamp: (Int64, Date)?
    private var watchSources: [DispatchSourceFileSystemObject] = []

    private var userPaused = false
    private var pausedByOcclusion = false
    private nonisolated(unsafe) var timer: Timer?
    private nonisolated(unsafe) var occlusionPollTimer: Timer?
    var automationForceVisible = false

    private(set) var zoom: CGFloat = 1
    private var isFit = true
    private var origin: CGPoint = .zero
    private var fitPending = true
    private var previousMagnificationScale: CGFloat = 1
    private var dragStart: NSPoint?
    private nonisolated(unsafe) var occlusionObserver: NSObjectProtocol?

    private enum Content {
        case raster(CGImageSource, Int, Int)
        case svg(NSImage)
        case pdf(PDFPage)
    }

    override var isFlipped: Bool { true }

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let pinch = NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnify(_:)))
        addGestureRecognizer(pinch)
        wantsLayer = true
        imageLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
            "contents": NSNull(),
            "hidden": NSNull(),
            "magnificationFilter": NSNull(),
            "minificationFilter": NSNull(),
            "contentsGravity": NSNull()
        ]
        layer?.addSublayer(imageLayer)
    }

    private let imageLayer = CALayer()
    private var layeredFrameIndex = -1

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        watchSources.forEach { $0.cancel() }
        timer?.invalidate()
        occlusionPollTimer?.invalidate()
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.occlusionChanged()
                }
            }
            window.makeFirstResponder(self)
        } else {
            stopTimer()
        }
        updatePlayback()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        markDirty()
    }

    override func setFrameSize(_ frameSize: NSSize) {
        let oldSize = bounds.size
        super.setFrameSize(frameSize)
        guard displaySize.width > 0, displaySize.height > 0 else { return }
        if isFit || fitPending {
            applyFit()
        } else if oldSize.width > 0, oldSize.height > 0 {
            let center = imagePoint(at: NSPoint(x: oldSize.width / 2, y: oldSize.height / 2), oldOrigin: origin, oldZoom: zoom)
            origin = CGPoint(x: center.x - (frameSize.width / 2) / zoom, y: center.y - (frameSize.height / 2) / zoom)
            clampOrigin()
        }
        syncImageLayer()
        needsDisplay = true
    }

    func load(url: URL, keepZoom: Bool = false) {
        self.url = url
        generation += 1
        let gen = generation
        stopTimer()
        content = nil
        frameCache.removeAll()
        decodeInFlight.removeAll()
        decodedFromCurrentSource = 0
        recreatingSource = false
        layeredFrameIndex = -1
        imageLayer.contents = nil
        imageLayer.isHidden = true
        frameIndex = 0
        playsCompleted = 0
        userPaused = false
        if !keepZoom {
            isFit = true
            fitPending = true
        }
        DispatchQueue.main.async { [weak self] in
            self?.onLoading?()
        }
        onInfo?(nil)
        emitPlaybackState()
        installWatchers(for: url)
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            loadPDF(url: url, generation: gen)
        } else if ext == "svg" {
            loadSVG(url: url, generation: gen)
        } else {
            loadRaster(url: url, generation: gen)
        }
    }

    func reloadIfChanged() {
        guard let url else { return }
        let stamp = stamp(for: url)
        if let stamp, let fileStamp, stamp.0 == fileStamp.0, stamp.1 == fileStamp.1 {
            return
        }
        if fileStamp != nil || content != nil {
            load(url: url, keepZoom: true)
        }
    }

    private func stamp(for url: URL) -> (Int64, Date)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              let modified = attrs[.modificationDate] as? Date else { return nil }
        return (size.int64Value, modified)
    }

    private func installWatchers(for url: URL) {
        watchSources.forEach { $0.cancel() }
        watchSources.removeAll()
        let urls = [url, url.deletingLastPathComponent()]
        for target in urls {
            let fd = open(target.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .link, .revoke],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.reloadIfChanged()
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            watchSources.append(source)
        }
    }

    private func loadPDF(url: URL, generation gen: Int) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let document = PDFDocument(url: url)
            let page = document?.page(at: 0)
            let stampSize = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                guard let page else { self.loadFailed(); return }
                self.fileStamp = self.stamp(for: url)
                self.fileSize = stampSize?.int64Value ?? 0
                self.content = .pdf(page)
                self.displaySize = page.bounds(for: .cropBox).size
                self.frameCount = 1
                self.delays = []
                self.loopCount = 0
                self.finishLoading()
            }
        }
    }

    private func loadSVG(url: URL, generation gen: Int) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = NSImage(contentsOf: url)
            let stampSize = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                guard let image, image.size.width > 0, image.size.height > 0 else { self.loadFailed(); return }
                self.fileStamp = self.stamp(for: url)
                self.fileSize = stampSize?.int64Value ?? 0
                self.content = .svg(image)
                self.displaySize = image.size
                self.frameCount = 1
                self.delays = []
                self.loopCount = 0
                self.finishLoading()
            }
        }
    }

    private struct RasterMeta {
        var delays: [Double]
        var loopCount: Int
        var frameCount: Int
        var pixelSize: CGSize
        var staticIndex: Int
        var orientation: Int
    }

    private func loadRaster(url: URL, generation gen: Int) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == gen else { return }
                    self.loadFailed()
                }
                return
            }
            let meta = Self.rasterMeta(source: source)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let sizeValue = attrs?[.size] as? NSNumber
            let firstFrame = Self.decodeFrame(source: source, index: meta.frameCount > 1 ? 0 : meta.staticIndex, applyOrientationTransform: meta.orientation != 1)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == gen else { return }
                guard meta.frameCount > 0, meta.pixelSize.width > 0, meta.pixelSize.height > 0, firstFrame != nil else {
                    self.loadFailed()
                    return
                }
                self.fileStamp = self.stamp(for: url)
                self.fileSize = sizeValue?.int64Value ?? 0
                self.content = .raster(source, meta.staticIndex, meta.orientation)
                self.displaySize = meta.pixelSize
                self.frameCount = meta.frameCount
                self.delays = meta.delays
                self.loopCount = meta.loopCount
                if let firstFrame {
                    self.frameCache[meta.frameCount > 1 ? 0 : meta.staticIndex] = firstFrame
                }
                self.finishLoading()
            }
        }
    }

    private nonisolated static func rasterMeta(source: CGImageSource) -> RasterMeta {
        let count = CGImageSourceGetCount(source)
        let typeId = CGImageSourceGetType(source) as String? ?? ""
        let global = CGImageSourceCopyProperties(source, nil) as? [String: Any] ?? [:]
        var animation: [String: Any]?
        for key in ["{GIF}", "{PNG}", "{WebP}"] {
            if let dict = global[key] as? [String: Any], dict["FrameInfo"] != nil {
                animation = dict
                break
            }
        }
        let firstProps = count > 0 ? (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]) : [:]
        let orientation = number(firstProps[kCGImagePropertyOrientation as String]) ?? 1
        let swap = orientation >= 5 && orientation <= 8
        if typeId == "com.apple.icns" {
            var bestIndex = 0
            var bestSize = CGSize.zero
            var bestArea = -1.0
            for i in 0..<count {
                let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [String: Any] ?? [:]
                let w = number(props[kCGImagePropertyPixelWidth as String]) ?? 0
                let h = number(props[kCGImagePropertyPixelHeight as String]) ?? 0
                if w * h > bestArea {
                    bestArea = w * h
                    bestIndex = i
                    bestSize = CGSize(width: w, height: h)
                }
            }
            return RasterMeta(delays: [0], loopCount: 0, frameCount: 1, pixelSize: bestSize, staticIndex: bestIndex, orientation: 1)
        }
        if let animation, count > 1, let frameInfos = animation["FrameInfo"] as? [[String: Any]], frameInfos.count > 1 {
            var delays: [Double] = []
            for info in frameInfos {
                var delay = number(info[kCGImagePropertyGIFUnclampedDelayTime as String])
                    ?? number(info["UnclampedDelayTime"])
                    ?? number(info[kCGImagePropertyGIFDelayTime as String])
                    ?? number(info["DelayTime"])
                    ?? 0.1
                if delay < 0.02 {
                    delay = 0.1
                }
                delays.append(delay)
            }
            while delays.count < count {
                delays.append(delays.last ?? 0.1)
            }
            var canvas = CGSize(
                width: number(animation["CanvasPixelWidth"]) ?? (number(firstProps[kCGImagePropertyPixelWidth as String]) ?? 0),
                height: number(animation["CanvasPixelHeight"]) ?? (number(firstProps[kCGImagePropertyPixelHeight as String]) ?? 0)
            )
            if swap {
                canvas = CGSize(width: canvas.height, height: canvas.width)
            }
            let loop = Int(number(animation["LoopCount"]) ?? 0)
            return RasterMeta(delays: Array(delays.prefix(count)), loopCount: loop, frameCount: count, pixelSize: canvas, staticIndex: 0, orientation: Int(orientation))
        }
        var size = CGSize(
            width: number(firstProps[kCGImagePropertyPixelWidth as String]) ?? 0,
            height: number(firstProps[kCGImagePropertyPixelHeight as String]) ?? 0
        )
        if swap {
            size = CGSize(width: size.height, height: size.width)
        }
        return RasterMeta(delays: [], loopCount: 0, frameCount: count > 0 ? 1 : 0, pixelSize: size, staticIndex: 0, orientation: Int(orientation))
    }

    private nonisolated static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber {
            return value.doubleValue
        }
        if let value = value as? Double {
            return value
        }
        if let value = value as? Int {
            return Double(value)
        }
        if let value = value as? String {
            return Double(value)
        }
        return nil
    }

    private nonisolated static func decodeFrame(source: CGImageSource, index: Int, applyOrientationTransform: Bool) -> CGImage? {
        if applyOrientationTransform {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true
            ] as CFDictionary
            return CGImageSourceCreateThumbnailAtIndex(source, index, options)
        }
        return CGImageSourceCreateImageAtIndex(source, index, nil)
    }

    private func loadFailed() {
        content = nil
        frameCache.removeAll()
        displaySize = .zero
        frameCount = 0
        onFailure?()
        onInfo?(nil)
        emitPlaybackState()
        markDirty()
    }

    private func finishLoading() {
        if isFit || fitPending {
            applyFit()
        } else {
            clampOrigin()
        }
        fitPending = false
        let info = ImagePreviewInfo(
            pixelWidth: Int(displaySize.width.rounded()),
            pixelHeight: Int(displaySize.height.rounded()),
            fileSize: fileSize,
            frameCount: frameCount
        )
        onInfo?(info)
        markDirty()
        updatePlayback()
        emitPlaybackState()
        if isAnimated {
            ensureFrame(frameIndex + 1)
        }
    }

    private var isAnimated: Bool {
        frameCount > 1 && delays.count == frameCount
    }

    var automationState: [String: Any] {
        var state: [String: Any] = [
            "loaded": content != nil,
            "zoomPercent": Int((zoom * 100).rounded()),
            "isFit": isFit,
            "frameIndex": frameIndex,
            "frameCount": frameCount,
            "userPaused": userPaused,
            "pausedByOcclusion": pausedByOcclusion,
            "windowVisible": isWindowVisible,
            "hasTimer": timer != nil,
            "playing": isEffectivelyPlaying,
            "fileSize": Int(fileSize)
        ]
        if let fit = fitZoom {
            state["fitZoomPercent"] = Double((Double(fit) * 1000).rounded()) / 10.0
        }
        state["pixelWidth"] = Int(displaySize.width.rounded())
        state["pixelHeight"] = Int(displaySize.height.rounded())
        return state
    }

    func automationControl(action: String, percent: Int?, dx: Double, dy: Double, frame: Int? = nil) -> Bool {
        guard content != nil else { return false }
        switch action {
        case "zoom-in":
            zoomBy(factor: 1.25, at: centerPoint)
        case "zoom-out":
            zoomBy(factor: 0.8, at: centerPoint)
        case "fit":
            applyFitMode()
        case "actual":
            setZoom(1, anchoredAt: centerPoint)
        case "set-zoom-percent":
            guard let percent else { return false }
            setZoom(CGFloat(percent) / 100, anchoredAt: centerPoint)
        case "pan":
            origin.x -= CGFloat(dx) / zoom
            origin.y -= CGFloat(dy) / zoom
            clampOrigin()
            markDirty()
        case "toggle-play":
            togglePlay()
        case "seek":
            guard let frame else { return false }
            seek(toFrame: frame)
        case "force-visible":
            automationForceVisible = true
            pausedByOcclusion = false
            updatePlayback()
        case "clear-force-visible":
            automationForceVisible = false
            occlusionChanged()
        default:
            return false
        }
        return true
    }

    private var centerPoint: NSPoint {
        NSPoint(x: bounds.width / 2, y: bounds.height / 2)
    }

    private var fitZoom: CGFloat? {
        guard displaySize.width > 0, displaySize.height > 0, bounds.width > 0, bounds.height > 0 else { return nil }
        return min(min(bounds.width / displaySize.width, bounds.height / displaySize.height), 1)
    }

    private func applyFitMode() {
        isFit = true
        applyFit()
    }

    private func applyFit() {
        guard let fitZoom else { return }
        zoom = fitZoom
        origin = CGPoint(
            x: (displaySize.width - bounds.width / zoom) / 2,
            y: (displaySize.height - bounds.height / zoom) / 2
        )
        markDirty()
    }

    private func setZoom(_ newZoom: CGFloat, anchoredAt anchor: NSPoint) {
        guard displaySize.width > 0, bounds.width > 0 else { return }
        let clamped = min(max(newZoom, 0.1), 32)
        let anchorImage = CGPoint(x: origin.x + anchor.x / zoom, y: origin.y + anchor.y / zoom)
        zoom = clamped
        if let fit = fitZoom, abs(clamped - fit) < 0.0001 {
            isFit = true
        } else {
            isFit = false
        }
        origin = CGPoint(x: anchorImage.x - anchor.x / zoom, y: anchorImage.y - anchor.y / zoom)
        clampOrigin()
        markDirty()
    }

    private func zoomBy(factor: CGFloat, at anchor: NSPoint) {
        fitPending = false
        isFit = false
        setZoom(zoom * factor, anchoredAt: anchor)
        isFit = false
    }

    private func imagePoint(at point: NSPoint, oldOrigin: CGPoint, oldZoom: CGFloat) -> CGPoint {
        CGPoint(x: oldOrigin.x + point.x / oldZoom, y: oldOrigin.y + point.y / oldZoom)
    }

    private func clampOrigin() {
        guard displaySize.width > 0, bounds.width > 0, bounds.height > 0, zoom > 0 else { return }
        let viewImageWidth = bounds.width / zoom
        let viewImageHeight = bounds.height / zoom
        let minX = displaySize.width <= viewImageWidth ? (displaySize.width - viewImageWidth) / 2 : 0
        let maxX = displaySize.width <= viewImageWidth ? minX : displaySize.width - viewImageWidth
        let minY = displaySize.height <= viewImageHeight ? (displaySize.height - viewImageHeight) / 2 : 0
        let maxY = displaySize.height <= viewImageHeight ? minY : displaySize.height - viewImageHeight
        origin.x = min(max(origin.x, minX), maxX)
        origin.y = min(max(origin.y, minY), maxY)
    }

    private func syncImageLayer() {
        guard let content else {
            imageLayer.isHidden = true
            return
        }
        switch content {
        case .raster:
            layer?.masksToBounds = true
            imageLayer.isHidden = false
            imageLayer.frame = displayRect
            imageLayer.contentsGravity = .resize
            imageLayer.magnificationFilter = zoom > 2 ? .nearest : .linear
            imageLayer.minificationFilter = .linear
            let index = isAnimated ? frameIndex : staticFrameIndex
            if layeredFrameIndex != index, let image = frameCache[index] {
                imageLayer.contents = image
                layeredFrameIndex = index
            }
        case .svg, .pdf:
            imageLayer.isHidden = true
        }
    }

    private func markDirty() {
        syncImageLayer()
        needsDisplay = true
    }

    private var displayRect: NSRect {
        NSRect(
            x: -origin.x * zoom,
            y: -origin.y * zoom,
            width: displaySize.width * zoom,
            height: displaySize.height * zoom
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.windowBackgroundColor.setFill()
        context.fill(bounds)
        guard let content, displaySize.width > 0, displaySize.height > 0 else { return }
        let rect = displayRect
        let visibleRect = rect.intersection(dirtyRect)
        guard !visibleRect.isEmpty else { return }
        context.saveGState()
        context.clip(to: rect)
        drawCheckerboard(in: rect, visibleRect: visibleRect, context: context)
        let previousInterpolation = context.interpolationQuality
        context.interpolationQuality = zoom > 2 ? .none : .high
        switch content {
        case .raster:
            break
        case .svg(let image):
            image.draw(in: rect, from: NSRect(origin: .zero, size: image.size), operation: .sourceOver, fraction: 1)
        case .pdf(let page):
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: rect.width / displaySize.width, y: -rect.height / displaySize.height)
            page.draw(with: .cropBox, to: context)
            context.restoreGState()
        }
        context.interpolationQuality = previousInterpolation
        context.restoreGState()
    }

    private func drawCheckerboard(in rect: NSRect, visibleRect: NSRect, context: CGContext) {
        guard let base = NSColor.windowBackgroundColor.usingColorSpace(.deviceRGB) else { return }
        let luminance = base.redComponent * 0.299 + base.greenComponent * 0.587 + base.blueComponent * 0.114
        let otherSource: NSColor = luminance > 0.5 ? .black : .white
        let other = base.blended(withFraction: 0.08, of: otherSource) ?? base
        base.setFill()
        context.fill(visibleRect)
        other.setFill()
        let square: CGFloat = 8
        let firstColumn = Int(floor((visibleRect.minX - rect.minX) / square))
        var row = Int(floor((visibleRect.minY - rect.minY) / square))
        var y = rect.minY + CGFloat(row) * square
        while y < visibleRect.maxY {
            var column = firstColumn
            var x = rect.minX + CGFloat(column) * square
            while x < visibleRect.maxX {
                if (row + column).isMultiple(of: 2) {
                    context.fill(CGRect(x: x, y: y, width: min(square, visibleRect.maxX - x), height: min(square, visibleRect.maxY - y)))
                }
                x += square
                column += 1
            }
            y += square
            row += 1
        }
    }

    private var staticFrameIndex: Int {
        guard case .raster(_, let index, _) = content else { return 0 }
        return index
    }

    private func ensureFrame(_ index: Int) {
        guard case .raster(let source, let staticIndex, let orientation) = content else { return }
        let target = isAnimated ? ((index % frameCount) + frameCount) % frameCount : staticIndex
        guard frameCache[target] == nil, !decodeInFlight.contains(target) else { return }
        decodeInFlight.insert(target)
        decodedFromCurrentSource += 1
        if isAnimated && decodedFromCurrentSource >= 8 {
            decodedFromCurrentSource = 0
            recreateSource()
        }
        let gen = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = Self.decodeFrame(source: source, index: target, applyOrientationTransform: orientation != 1)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.decodeInFlight.remove(target)
                guard self.generation == gen, let image else { return }
                self.frameCache[target] = image
                self.evictFrameCache()
                if target == self.frameIndex || (!self.isAnimated && target == self.staticFrameIndex) {
                    self.markDirty()
                }
            }
        }
    }

    private func recreateSource() {
        guard isAnimated, !recreatingSource, let url else { return }
        recreatingSource = true
        let gen = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fresh = CGImageSourceCreateWithURL(url as CFURL, nil)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.recreatingSource = false
                guard self.generation == gen, let fresh,
                      case .raster(_, let staticIndex, let orientation) = self.content else { return }
                self.content = .raster(fresh, staticIndex, orientation)
            }
        }
    }

    private func evictFrameCache() {
        guard isAnimated, frameCount > 0 else {
            if frameCache.count > 1 {
                let keep = staticFrameIndex
                frameCache = frameCache.filter { $0.key == keep }
            }
            return
        }
        let current = frameIndex
        frameCache = frameCache.filter { key, _ in
            let straight = abs(key - current)
            let wrapped = frameCount - straight
            return min(straight, wrapped) <= 2
        }
        if frameCache.count > 5 {
            let sorted = frameCache.keys.sorted { a, b in
                let da = min(abs(a - current), frameCount - abs(a - current))
                let db = min(abs(b - current), frameCount - abs(b - current))
                return da < db
            }
            for key in sorted.dropFirst(5) {
                frameCache.removeValue(forKey: key)
            }
        }
    }

    private var isWindowVisible: Bool {
        guard let window else { return false }
        if window.isMiniaturized { return false }
        if automationForceVisible { return true }
        return window.occlusionState.contains(.visible)
    }

    private var isEffectivelyPlaying: Bool {
        isAnimated && !userPaused && !pausedByOcclusion && window != nil && timer != nil
    }

    private func occlusionChanged() {
        if isWindowVisible {
            pausedByOcclusion = false
        } else if isAnimated && !userPaused {
            pausedByOcclusion = true
            stopTimer()
        }
        updatePlayback()
        emitPlaybackState()
        markDirty()
    }

    private func updatePlayback() {
        updatePlaybackInternal()
        emitPlaybackState()
    }

    private func updatePlaybackInternal() {
        guard isAnimated, let content else {
            stopTimer()
            return
        }
        _ = content
        if userPaused {
            stopTimer()
            stopOcclusionPoll()
            return
        }
        if pausedByOcclusion || window == nil {
            stopTimer()
            if window != nil {
                startOcclusionPoll()
            }
            return
        }
        if !isWindowVisible {
            pausedByOcclusion = true
            stopTimer()
            startOcclusionPoll()
            return
        }
        stopOcclusionPoll()
        if timer == nil {
            scheduleNextFrame()
        }
    }

    private func scheduleNextFrame() {
        stopTimer()
        guard isAnimated, frameIndex >= 0, frameIndex < delays.count else { return }
        let delay = max(delays[frameIndex], 0.01)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advanceFrame()
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func startOcclusionPoll() {
        guard occlusionPollTimer == nil else { return }
        occlusionPollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.userPaused, self.isWindowVisible else { return }
                self.pausedByOcclusion = false
                self.stopOcclusionPoll()
                self.updatePlayback()
            }
        }
    }

    private func stopOcclusionPoll() {
        occlusionPollTimer?.invalidate()
        occlusionPollTimer = nil
    }

    private func advanceFrame() {
        timer = nil
        guard isAnimated, !userPaused else { return }
        if !isWindowVisible {
            pausedByOcclusion = true
            return
        }
        guard window != nil else { return }
        var next = frameIndex + 1
        if next >= frameCount {
            if loopCount > 0 && playsCompleted >= loopCount - 1 {
                userPaused = true
                markDirty()
                emitPlaybackState()
                return
            }
            playsCompleted += 1
            next = 0
        }
        frameIndex = next
        ensureFrame(frameIndex)
        ensureFrame(frameIndex + 1)
        evictFrameCache()
        markDirty()
        scheduleNextFrame()
        emitPlaybackState()
    }

    private func emitPlaybackState() {
        let state: ImagePlaybackState? = isAnimated && content != nil
            ? ImagePlaybackState(frameIndex: frameIndex, frameCount: frameCount, isPlaying: isEffectivelyPlaying)
            : nil
        guard state != lastEmittedPlayback else { return }
        lastEmittedPlayback = state
        onPlayback?(state)
    }

    func seek(toFrame frame: Int) {
        guard isAnimated, frameCount > 0 else { return }
        userPaused = true
        stopTimer()
        frameIndex = min(max(frame, 0), frameCount - 1)
        ensureFrame(frameIndex)
        ensureFrame(frameIndex + 1)
        evictFrameCache()
        markDirty()
        emitPlaybackState()
    }

    func togglePlay() {
        guard isAnimated else { return }
        if userPaused {
            userPaused = false
            if frameIndex == frameCount - 1 && loopCount > 0 && playsCompleted >= loopCount - 1 {
                frameIndex = 0
                playsCompleted = 0
            }
            pausedByOcclusion = !isWindowVisible
            updatePlayback()
        } else {
            userPaused = true
            stopTimer()
        }
        markDirty()
        emitPlaybackState()
    }

    @objc private func handleMagnify(_ gesture: NSMagnificationGestureRecognizer) {
        guard content != nil else { return }
        if gesture.state == .began {
            previousMagnificationScale = 1
        }
        let scale = 1 + gesture.magnification
        let factor = scale / previousMagnificationScale
        previousMagnificationScale = scale
        if factor.isFinite, factor > 0, factor != 1 {
            isFit = false
            fitPending = false
            setZoom(zoom * factor, anchoredAt: gesture.location(in: self))
            isFit = false
        }
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            previousMagnificationScale = 1
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard content != nil else {
            super.scrollWheel(with: event)
            return
        }
        let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.deltaX * 16
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY * 16
        origin.x -= CGFloat(dx) / zoom
        origin.y -= CGFloat(dy) / zoom
        clampOrigin()
        markDirty()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragStart = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard content != nil, let dragStart else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        origin.x -= (point.x - dragStart.x) / zoom
        origin.y -= (point.y - dragStart.y) / zoom
        self.dragStart = point
        clampOrigin()
        markDirty()
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        super.mouseUp(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 {
            togglePlay()
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let characters = event.charactersIgnoringModifiers ?? ""
        switch characters {
        case "+", "=":
            zoomBy(factor: 1.25, at: centerPoint)
            return true
        case "-", "_":
            zoomBy(factor: 0.8, at: centerPoint)
            return true
        case "0":
            applyFitMode()
            return true
        case "1":
            setZoom(1, anchoredAt: centerPoint)
            return true
        default:
            break
        }
        switch event.keyCode {
        case 24:
            zoomBy(factor: 1.25, at: centerPoint)
            return true
        case 27:
            zoomBy(factor: 0.8, at: centerPoint)
            return true
        case 69:
            zoomBy(factor: 1.25, at: centerPoint)
            return true
        case 78:
            zoomBy(factor: 0.8, at: centerPoint)
            return true
        case 29:
            applyFitMode()
            return true
        case 18:
            setZoom(1, anchoredAt: centerPoint)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }
}
