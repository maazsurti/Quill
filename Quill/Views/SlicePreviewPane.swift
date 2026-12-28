import AppKit
import Metal
import MetalKit
import OpenDeviceHubEngine
import SwiftUI

struct SlicePreviewPane: View {
    @Bindable var controller: WorkspaceController
    @AppStorage("preview.showDeviceFrame") private var showDeviceFrame = true
    @State private var confirmDelete = false

    private var streamService: SimulatorStreamService {
        controller.simulatorStream
    }

    private let minZoom: CGFloat = 0.5
    private let maxZoom: CGFloat = 2.5
    private let zoomStep: CGFloat = 0.25

    private var autoSliceBinding: Binding<Bool> {
        Binding(
            get: { controller.isAutoSliceEnabled },
            set: { enabled in
                controller.setAutoSliceEnabled(enabled)
            }
        )
    }

    var body: some View {
        VStack(spacing: 8) {
            topControlBar
                .padding(.horizontal, 10)
                .padding(.top, 8)

            streamContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 8)

            bottomControlBar
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if streamService.state == .idle {
                await streamService.start()
            }
        }
        .confirmationDialog(
            "Delete \(streamService.deviceName ?? "Simulator")?",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let udid = streamService.selectedUDID else { return }
                Task { await streamService.delete(udid: udid) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the simulator and its app data.")
        }
    }

    private var bottomControlBar: some View {
        HStack(spacing: 6) {
            Text(controller.slicePreviewSummary ?? stateCaption)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            if abs(controller.previewZoomScale - 1.0) > 0.01 {
                Button {
                    controller.previewZoomScale = 1.0
                } label: {
                    Text("\(Int((controller.previewZoomScale * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                }
                .controlSize(.mini)
                .help("Reset zoom to Fit")
                .accessibilityLabel("Reset zoom")
            }

            Spacer(minLength: 4)

            if streamService.state == .streaming {
                Button {
                    streamService.pressHome()
                } label: {
                    Image(systemName: "house")
                }
                .controlSize(.small)
                .help("Go to Home")
                .accessibilityLabel("Go to Home")
                .accessibilityIdentifier("preview.home")

                Button {
                    streamService.openAppSwitcher()
                } label: {
                    Image(systemName: "square.stack")
                }
                .controlSize(.small)
                .help("App Switcher")
                .accessibilityLabel("App Switcher")
                .accessibilityIdentifier("preview.appSwitcher")
            }

            Button {
                controller.sliceActiveFile()
                if streamService.state != .streaming {
                    Task { await streamService.start() }
                }
            } label: {
                if controller.isSlicing {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Label("Slice", systemImage: "bolt.fill")
                        .fixedSize()
                }
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            .disabled(controller.isSlicing || controller.activeDocument?.url.pathExtension.lowercased() != "swift")
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 6) {
            Menu {
                if streamService.devices.isEmpty {
                    Text("No Simulators Found")
                } else {
                    ForEach(streamService.devices, id: \.udid) { device in
                        Button {
                            Task { await streamService.start(preferredUDID: device.udid) }
                        } label: {
                            HStack {
                                if device.udid == streamService.selectedUDID {
                                    Image(systemName: "checkmark")
                                }
                                Text(device.state == .booted ? "\(device.name) (Booted)" : device.name)
                            }
                        }
                    }
                }

                Divider()

                Button("Add / Manage Simulators…") {
                    WindowActions.shared.simulators?()
                }
                Button("Refresh List") {
                    streamService.refreshDevices()
                }

                if let udid = streamService.selectedUDID {
                    Divider()
                    Button("Shutdown Selected") {
                        Task { await streamService.shutdown(udid: udid) }
                    }
                    Button("Delete Selected…", role: .destructive) {
                        confirmDelete = true
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(streamService.state == .streaming ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 6, height: 6)
                    Text(streamService.deviceName ?? "Simulator")
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)

            Menu {
                Toggle("Show Device Frame", isOn: $showDeviceFrame)
                Toggle("Auto-Reload on Change", isOn: autoSliceBinding)

                Divider()

                Menu("Zoom (\(Int((controller.previewZoomScale * 100).rounded()))%)") {
                    Button("Zoom In") {
                        controller.previewZoomScale = min(maxZoom, controller.previewZoomScale + zoomStep)
                    }
                    .disabled(controller.previewZoomScale >= maxZoom)

                    Button("Zoom Out") {
                        controller.previewZoomScale = max(minZoom, controller.previewZoomScale - zoomStep)
                    }
                    .disabled(controller.previewZoomScale <= minZoom)

                    Button("Reset to Fit (100%)") {
                        controller.previewZoomScale = 1.0
                    }
                    .disabled(abs(controller.previewZoomScale - 1.0) < 0.01)
                }

                Divider()

                Button(streamService.state == .streaming ? "Pause Stream" : "Connect to Simulator") {
                    if streamService.state == .streaming {
                        streamService.stop()
                    } else {
                        Task { await streamService.start() }
                    }
                }

                Button("Open in Separate Window") {
                    PreviewWindowController.shared.show(controller: controller)
                }

                Divider()

                Button("Add / Manage Simulators…") {
                    WindowActions.shared.simulators?()
                }

                Button("Delete Selected Simulator…", role: .destructive) {
                    confirmDelete = true
                }
                .disabled(streamService.selectedUDID == nil)
            } label: {
                Image(systemName: "gearshape")
            }
            .menuIndicator(.hidden)
            .controlSize(.small)
            .help("Preview Settings")
            .accessibilityLabel("Preview Settings")
            .accessibilityIdentifier("preview.settingsMenu")
        }
    }

    @ViewBuilder
    private var streamContent: some View {
        switch streamService.state {
        case .streaming:
            GeometryReader { proxy in
                ScrollView([.horizontal, .vertical], showsIndicators: controller.previewZoomScale > 1.01) {
                    liveSurface
                        .frame(
                            width: proxy.size.width * controller.previewZoomScale,
                            height: proxy.size.height * controller.previewZoomScale
                        )
                        .frame(
                            minWidth: proxy.size.width,
                            minHeight: proxy.size.height,
                            alignment: .center
                        )
                }
            }
        case .starting:
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Attaching IOSurface framebuffer…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .noBootedSimulator:
            VStack(spacing: 8) {
                Image(systemName: "iphone.slash")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                Text("No Booted Simulator")
                    .font(.headline)
                Text("Pick a simulator above or manage them in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Retry") {
                    streamService.refreshDevices()
                    Task { await streamService.start() }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
        case let .failed(message):
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.orange)
                Text("Simulator Unavailable")
                    .font(.headline)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Retry") {
                    streamService.refreshDevices()
                    Task { await streamService.start() }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
        case .idle:
            VStack(spacing: 8) {
                Image(systemName: "iphone")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Live Simulator")
                    .font(.headline)
                Button("Connect") {
                    Task { await streamService.start() }
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var liveSurface: some View {
        let surface = SimulatorLiveSurfaceView(service: streamService, onMagnify: handleMagnify)
        if showDeviceFrame {
            SimulatorDeviceFrame(
                deviceName: streamService.deviceName,
                metrics: streamService.deviceMetrics,
                frameSize: streamService.frameSize,
                onButtonChange: streamService.setHardwareButton
            ) {
                surface
            }
        } else {
            surface
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func handleMagnify(_ delta: CGFloat) {
        let next = controller.previewZoomScale * (1.0 + delta)
        controller.previewZoomScale = min(max(next, minZoom), maxZoom)
    }

    private var stateCaption: String {
        switch streamService.state {
        case .streaming:
            if let inputStatus = streamService.inputStatus {
                return inputStatus
            }
            return streamService.deviceName.map { "\($0) · live" } ?? "Live"
        case .starting:
            return "Connecting…"
        case .noBootedSimulator:
            return "No booted sim"
        case .failed:
            return "Unavailable"
        case .idle:
            return "Paused"
        }
    }
}

private struct SimulatorDeviceFrame<Content: View>: View {
    let deviceName: String?
    let metrics: DeviceMetrics?
    let frameSize: CGSize
    let onButtonChange: (HardwareButton, Bool) -> Void
    @ViewBuilder let content: Content

    private var isPad: Bool {
        if let metrics { return metrics.idiom == "pad" }
        return (deviceName ?? "").localizedCaseInsensitiveContains("ipad")
    }

    private var screenAspect: CGFloat {
        if frameSize.width > 0, frameSize.height > 0 {
            return frameSize.width / frameSize.height
        }
        if let metrics, metrics.screenWidthPoints > 0, metrics.screenHeightPoints > 0 {
            return CGFloat(metrics.screenWidthPoints / metrics.screenHeightPoints)
        }
        return isPad ? 3.0 / 4.0 : 393.0 / 852.0
    }

    var body: some View {
        GeometryReader { proxy in
            let availW = max(1, proxy.size.width - 20)
            let availH = max(1, proxy.size.height - 20)
            let bezelFraction: CGFloat = isPad ? 0.045 : 0.035
            let bodyAspect = (1.0 + bezelFraction * 2.0) / ((1.0 / max(screenAspect, 0.2)) + bezelFraction * 2.0)

            let bodyWidth: CGFloat = (availW / availH > bodyAspect) ? (availH * bodyAspect) : availW
            let bodyHeight: CGFloat = bodyWidth / bodyAspect
            let bezel = max(3, bodyWidth * (bezelFraction / (1.0 + bezelFraction * 2.0)))
            let screenWidth = max(1, bodyWidth - bezel * 2)
            let screenHeight = max(1, bodyHeight - bezel * 2)
            let screenRadius: CGFloat = metrics.map { CGFloat($0.screenCornerFraction) * screenWidth } ?? (isPad ? screenWidth * 0.025 : screenWidth * 0.13)
            let bodyRadius = screenRadius + bezel

            ZStack {
                RoundedRectangle(cornerRadius: bodyRadius, style: .continuous)
                    .fill(Color(nsColor: NSColor(white: 0.09, alpha: 1.0)))
                    .overlay {
                        RoundedRectangle(cornerRadius: bodyRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.28),
                                        Color.white.opacity(0.08),
                                        Color.white.opacity(0.20)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.25
                            )
                    }
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                    .frame(width: bodyWidth, height: bodyHeight)

                content
                    .frame(width: screenWidth, height: screenHeight)
                    .clipShape(RoundedRectangle(cornerRadius: screenRadius, style: .continuous))

                if !isPad {
                    sideButtons(bodyWidth: bodyWidth, bodyHeight: bodyHeight)
                        .zIndex(2)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func sideButtons(bodyWidth: CGFloat, bodyHeight: CGFloat) -> some View {
        let thickness: CGFloat = 2.5
        return ZStack {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.white.opacity(0.22))
                .frame(width: thickness, height: bodyHeight * 0.032)
                .offset(x: -bodyWidth / 2 - thickness * 0.4, y: -bodyHeight * 0.28)
                .allowsHitTesting(false)

            DeviceHardwareButton(
                side: .leading,
                height: bodyHeight * 0.068,
                label: "Volume Up",
                identifier: "preview.button.volumeUp",
                button: .volumeUp,
                onButtonChange: onButtonChange
            )
            .offset(x: -bodyWidth / 2 - 4, y: -bodyHeight * 0.19)

            DeviceHardwareButton(
                side: .leading,
                height: bodyHeight * 0.068,
                label: "Volume Down",
                identifier: "preview.button.volumeDown",
                button: .volumeDown,
                onButtonChange: onButtonChange
            )
            .offset(x: -bodyWidth / 2 - 4, y: -bodyHeight * 0.105)

            DeviceHardwareButton(
                side: .trailing,
                height: bodyHeight * 0.105,
                label: "Power",
                identifier: "preview.button.power",
                button: .lock,
                onButtonChange: onButtonChange
            )
            .offset(x: bodyWidth / 2 + 4, y: -bodyHeight * 0.18)
        }
    }
}

private struct DeviceHardwareButton: View {
    enum Side {
        case leading
        case trailing
    }

    let side: Side
    let height: CGFloat
    let label: String
    let identifier: String
    let button: HardwareButton
    let onButtonChange: (HardwareButton, Bool) -> Void

    @State private var isHovering = false
    @State private var isPressed = false

    private var barWidth: CGFloat {
        if isPressed { return 3.0 }
        if isHovering { return 4.5 }
        return 2.5
    }

    private var barShiftX: CGFloat {
        let sign: CGFloat = side == .leading ? -1 : 1
        if isPressed { return -0.5 * sign }
        if isHovering { return 2.0 * sign }
        return 0
    }

    private var barColor: Color {
        if isPressed { return Color.white.opacity(0.9) }
        if isHovering { return Color.white.opacity(0.65) }
        return Color.white.opacity(0.24)
    }

    var body: some View {
        ZStack(alignment: side == .leading ? .trailing : .leading) {
            Color.clear
            RoundedRectangle(cornerRadius: 1.75, style: .continuous)
                .fill(barColor)
                .frame(width: barWidth, height: height)
                .shadow(
                    color: isHovering ? Color.black.opacity(0.45) : .clear,
                    radius: isHovering ? 3 : 0,
                    x: side == .leading ? -1 : 1
                )
                .offset(x: barShiftX)
                .padding(side == .leading ? .trailing : .leading, 1.5)
        }
        .frame(width: 14, height: height + 6)
        .contentShape(Rectangle())
        .animation(.spring(response: 0.18, dampingFraction: 0.72), value: isHovering)
        .animation(.easeOut(duration: 0.08), value: isPressed)
        .onHover { hovering in
            isHovering = hovering
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressed {
                        isPressed = true
                        onButtonChange(button, true)
                    }
                }
                .onEnded { _ in
                    if isPressed {
                        isPressed = false
                        onButtonChange(button, false)
                    }
                }
        )
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

private struct SimulatorLiveSurfaceView: NSViewRepresentable {
    let service: SimulatorStreamService
    let onMagnify: (CGFloat) -> Void

    func makeNSView(context: Context) -> InteractiveMetalSurfaceView {
        let view = InteractiveMetalSurfaceView()
        view.service = service
        view.onMagnify = onMagnify
        service.onFrame = { [weak view] surface, size in
            view?.updateSurface(surface, frameSize: size)
        }
        return view
    }

    func updateNSView(_ nsView: InteractiveMetalSurfaceView, context: Context) {
        nsView.service = service
        nsView.onMagnify = onMagnify
        service.onFrame = { [weak nsView] surface, size in
            nsView?.updateSurface(surface, frameSize: size)
        }
        if nsView.hasSurface == false, let surface = service.latestSurface {
            nsView.updateSurface(surface, frameSize: service.frameSize)
        }
    }
}

final class InteractiveMetalSurfaceView: MTKView, MTKViewDelegate {
    weak var service: SimulatorStreamService?
    var onMagnify: ((CGFloat) -> Void)?
    var hasSurface: Bool { currentTexture != nil }

    func applyMagnificationDelta(_ delta: CGFloat) {
        onMagnify?(delta)
    }

    private let commandQueue: MTLCommandQueue?
    private let pipelineState: MTLRenderPipelineState?
    private let renderPassDescriptor = MTLRenderPassDescriptor()
    private var currentSurface: IOSurface?
    private var currentTexture: MTLTexture?
    private var currentFrameSize: CGSize = .zero

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };
    vertex VertexOut quillSliceVS(uint id [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
        float2 corners[4] = { float2(0, 0), float2(1, 0), float2(0, 1), float2(1, 1) };
        float2 p = corners[id];
        float2 pos = rect.xy + p * rect.zw;
        VertexOut out;
        out.position = float4(pos * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(p.x, 1.0 - p.y);
        return out;
    }
    fragment half4 quillSliceFS(VertexOut in [[stage_in]], texture2d<half> tex [[texture(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        return tex.sample(s, in.uv);
    }
    """

    init() {
        let device = MTLCreateSystemDefaultDevice()
        self.commandQueue = device?.makeCommandQueue()
        if let device,
           let library = try? device.makeLibrary(source: Self.shaderSource, options: nil) {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "quillSliceVS")
            desc.fragmentFunction = library.makeFunction(name: "quillSliceFS")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            self.pipelineState = try? device.makeRenderPipelineState(descriptor: desc)
        } else {
            self.pipelineState = nil
        }
        renderPassDescriptor.colorAttachments[0].loadAction = .clear
        renderPassDescriptor.colorAttachments[0].storeAction = .store
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        super.init(frame: .zero, device: device)
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        enableSetNeedsDisplay = true
        isPaused = true
        layer?.isOpaque = false
        colorPixelFormat = .bgra8Unorm
        if let metalLayer = layer as? CAMetalLayer {
            metalLayer.presentsWithTransaction = false
        }
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError()
    }

    func updateSurface(_ surface: IOSurface?, frameSize: CGSize) {
        currentFrameSize = frameSize
        guard let surface, let device else { return }
        if currentSurface !== surface || currentTexture == nil {
            currentSurface = surface
            let width = IOSurfaceGetWidth(surface)
            let height = IOSurfaceGetHeight(surface)
            guard width > 0, height > 0 else { return }
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            currentTexture = device.makeTexture(descriptor: desc, iosurface: surface, plane: 0)
        }
        needsDisplay = true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        needsDisplay = true
    }

    func draw(in view: MTKView) {
        guard let texture = currentTexture,
              let pipelineState,
              let commandQueue,
              let drawable = currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let dstSize = drawableSize
        let srcW = CGFloat(texture.width)
        let srcH = CGFloat(texture.height)
        guard srcW > 0, srcH > 0, dstSize.width > 0, dstSize.height > 0 else {
            return
        }

        let scale = min(dstSize.width / srcW, dstSize.height / srcH)
        let normW = Float((srcW * scale) / dstSize.width)
        let normH = Float((srcH * scale) / dstSize.height)
        let normX = (1.0 - normW) * 0.5
        let normY = (1.0 - normH) * 0.5
        var rect = SIMD4<Float>(normX, normY, normW, normH)

        renderPassDescriptor.colorAttachments[0].texture = drawable.texture
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            return
        }
        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func normalizedPoint(from event: NSEvent) -> CGPoint? {
        let local = convert(event.locationInWindow, from: nil)
        let rect = fittedVideoRect()
        guard rect.width > 0, rect.height > 0, rect.contains(local) else { return nil }
        let nx = (local.x - rect.minX) / rect.width
        let ny = 1.0 - ((local.y - rect.minY) / rect.height)
        return CGPoint(x: max(0, min(1, nx)), y: max(0, min(1, ny)))
    }

    private func fittedVideoRect() -> CGRect {
        guard currentFrameSize.width > 0, currentFrameSize.height > 0, bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        let scale = min(bounds.width / currentFrameSize.width, bounds.height / currentFrameSize.height)
        let width = currentFrameSize.width * scale
        let height = currentFrameSize.height * scale
        return CGRect(
            x: (bounds.width - width) / 2,
            y: (bounds.height - height) / 2,
            width: width,
            height: height
        )
    }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let point = normalizedPoint(from: event) else { return }
        service?.sendTouch(phase: .began, normalizedPoint: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let point = normalizedPoint(from: event) else { return }
        service?.sendTouch(phase: .moved, normalizedPoint: point)
    }

    override func mouseUp(with event: NSEvent) {
        guard let point = normalizedPoint(from: event) else { return }
        service?.sendTouch(phase: .ended, normalizedPoint: point)
    }

    override func magnify(with event: NSEvent) {
        onMagnify?(event.magnification)
    }
}

struct PreviewResizeHandle: View {
    @Binding var width: CGFloat

    private let minWidth: CGFloat = 220
    private let maxWidth: CGFloat = 900

    var body: some View {
        ResizeHandleRepresentable(width: $width, minWidth: minWidth, maxWidth: maxWidth)
            .frame(width: 10)
    }
}

private struct ResizeHandleRepresentable: NSViewRepresentable {
    @Binding var width: CGFloat
    let minWidth: CGFloat
    let maxWidth: CGFloat

    func makeNSView(context: Context) -> ResizeHandleNSView {
        let view = ResizeHandleNSView()
        view.onResize = { next in
            width = min(max(next, minWidth), maxWidth)
        }
        view.currentWidth = { width }
        return view
    }

    func updateNSView(_ nsView: ResizeHandleNSView, context: Context) {
        nsView.onResize = { next in
            width = min(max(next, minWidth), maxWidth)
        }
        nsView.currentWidth = { width }
    }
}

private final class ResizeHandleNSView: NSView {
    var onResize: ((CGFloat) -> Void)?
    var currentWidth: (() -> CGFloat)?
    private var dragStartX: CGFloat = 0
    private var dragStartWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        dragStartX = event.locationInWindow.x
        dragStartWidth = currentWidth?() ?? 340
    }

    override func mouseDragged(with event: NSEvent) {
        let delta = event.locationInWindow.x - dragStartX
        onResize?(dragStartWidth - delta)
    }
}

@MainActor
final class PreviewWindowController: NSObject, NSWindowDelegate {
    static let shared = PreviewWindowController()
    private var window: NSWindow?

    func show(controller: WorkspaceController) {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(rootView: SlicePreviewPane(controller: controller))
        let win = NSWindow(contentViewController: hosting)
        win.title = "Simulator Preview"
        win.setContentSize(NSSize(width: 390, height: 820))
        win.minSize = NSSize(width: 240, height: 420)
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        self.window = win
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
