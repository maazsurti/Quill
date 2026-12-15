import AppKit
import PDFKit
import SwiftUI

struct PDFPreviewView: View {
    let url: URL

    @State private var info: String?
    @State private var failed = false
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if failed {
                    PaneEmptyState(
                        title: "Can't Open PDF",
                        systemImage: "doc.questionmark",
                        message: "Quill can't read this file."
                    )
                } else {
                    PDFViewRepresentable(url: url, info: $info, failed: $failed)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("pdfViewer")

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
                .accessibilityIdentifier("pdfViewer.info")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PDFViewRepresentable: NSViewRepresentable {
    let url: URL
    @Binding var info: String?
    @Binding var failed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(info: $info, failed: $failed)
    }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        context.coordinator.load(url: url, into: view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        guard view.document?.documentURL != url else { return }
        context.coordinator.load(url: url, into: view)
    }

    static func dismantleNSView(_ nsView: PDFView, coordinator: Coordinator) {
        coordinator.cancel()
        nsView.document = nil
    }

    @MainActor
    final class Coordinator {
        @Binding var info: String?
        @Binding var failed: Bool
        private var task: Task<Void, Never>?
        private var generation = 0

        init(info: Binding<String?>, failed: Binding<Bool>) {
            _info = info
            _failed = failed
        }

        func cancel() {
            generation += 1
            task?.cancel()
            task = nil
        }

        func load(url: URL, into view: PDFView) {
            generation += 1
            let gen = generation
            task?.cancel()
            task = Task { @MainActor [weak self] in
                guard let self, self.generation == gen, !Task.isCancelled else { return }
                guard let document = PDFDocument(url: url), document.pageCount > 0 else {
                    view.document = nil
                    self.fail(gen: gen)
                    return
                }
                view.document = document
                self.failed = false
                self.info = Self.footerText(pageCount: document.pageCount, url: url)
            }
        }

        private func fail(gen: Int) {
            guard generation == gen else { return }
            failed = true
            info = nil
        }

        private static func footerText(pageCount: Int, url: URL) -> String {
            var parts = [pageCount == 1 ? "1 page" : "\(pageCount) pages"]
            if let fileSize = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value, fileSize > 0 {
                parts.append(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
            }
            return parts.joined(separator: " · ")
        }
    }
}
