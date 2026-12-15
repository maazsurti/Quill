import AppKit
import AVFoundation
import AVKit
import SwiftUI

struct VideoPreviewView: View {
    let url: URL

    @State private var info: String?
    @State private var failed = false
    @State private var loading = true
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if !failed {
                    VideoPlayerRepresentable(url: url, info: $info, failed: $failed, loading: $loading)
                }
                if loading && !failed {
                    ProgressView()
                        .controlSize(.small)
                }
                if failed {
                    VStack(spacing: 6) {
                        Text("Can't Play Video")
                            .font(chrome.font(13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("Quill can't read this file.")
                            .font(chrome.font(11))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("videoViewer.emptyState")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("videoViewer")

            if let info {
                Divider()
                HStack(spacing: 0) {
                    Text(info)
                        .font(chrome.font(11))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: chrome.height(22))
                .background(Color(nsColor: .windowBackgroundColor))
                .accessibilityIdentifier("videoViewer.info")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct VideoPlayerRepresentable: NSViewRepresentable {
    let url: URL
    @Binding var info: String?
    @Binding var failed: Bool
    @Binding var loading: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(info: $info, failed: $failed, loading: $loading)
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        view.player = AVPlayer(url: url)
        context.coordinator.load(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        let currentURL = (view.player?.currentItem?.asset as? AVURLAsset)?.url
        guard currentURL != url else { return }
        if let player = view.player {
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
        } else {
            view.player = AVPlayer(url: url)
        }
        context.coordinator.load(url: url)
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: Coordinator) {
        coordinator.cancel()
        nsView.player?.pause()
    }

    @MainActor
    final class Coordinator {
        @Binding var info: String?
        @Binding var failed: Bool
        @Binding var loading: Bool
        private var task: Task<Void, Never>?
        private var generation = 0

        init(info: Binding<String?>, failed: Binding<Bool>, loading: Binding<Bool>) {
            _info = info
            _failed = failed
            _loading = loading
        }

        func cancel() {
            generation += 1
            task?.cancel()
            task = nil
        }

        func load(url: URL) {
            generation += 1
            let gen = generation
            task?.cancel()
            task = Task { @MainActor [weak self] in
                guard let self, self.generation == gen else { return }
                self.loading = true
                do {
                    let asset = AVURLAsset(url: url)
                    guard try await asset.load(.isPlayable) else {
                        self.fail(gen: gen)
                        return
                    }
                    let duration = try await asset.load(.duration)
                    let seconds = CMTimeGetSeconds(duration)
                    guard seconds.isFinite, seconds >= 0 else {
                        self.fail(gen: gen)
                        return
                    }
                    var sizeText: String?
                    if let track = try await asset.loadTracks(withMediaType: .video).first {
                        let naturalSize = try await track.load(.naturalSize)
                        let transform = try await track.load(.preferredTransform)
                        let transformed = CGRect(origin: .zero, size: naturalSize).applying(transform)
                        let width = Int(abs(transformed.width).rounded())
                        let height = Int(abs(transformed.height).rounded())
                        if width > 0, height > 0 {
                            sizeText = "\(width) × \(height)"
                        }
                    }
                    guard self.generation == gen, !Task.isCancelled else { return }
                    let fileSize = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
                    var parts: [String] = []
                    if let sizeText {
                        parts.append(sizeText)
                    }
                    parts.append(Self.durationText(seconds: seconds))
                    if let fileSize {
                        parts.append(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
                    }
                    self.loading = false
                    self.info = parts.joined(separator: " · ")
                } catch {
                    self.fail(gen: gen)
                }
            }
        }

        private func fail(gen: Int) {
            guard generation == gen else { return }
            loading = false
            failed = true
            info = nil
        }

        private static func durationText(seconds: Double) -> String {
            let total = Int(seconds)
            if total >= 3600 {
                return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            }
            return String(format: "%d:%02d", total / 60, total % 60)
        }
    }
}
