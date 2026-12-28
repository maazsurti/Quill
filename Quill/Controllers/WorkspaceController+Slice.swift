import AppKit
import Foundation

extension WorkspaceController {
    func togglePreview() {
        isPreviewVisible.toggle()
    }

    func setAutoSliceEnabled(_ enabled: Bool) {
        isAutoSliceEnabled = enabled
        if enabled {
            if activeDocument?.url.pathExtension.lowercased() == "swift" {
                sliceActiveFile()
                if simulatorStream.state != .streaming {
                    Task { await simulatorStream.start() }
                }
            }
        } else {
            autoSliceTask?.cancel()
        }
    }

    func scheduleAutoSliceIfNeeded(for document: OpenDocument) {
        guard isAutoSliceEnabled,
              isPreviewVisible,
              document.id == activeDocument?.id,
              document.url.pathExtension.lowercased() == "swift" else {
            return
        }

        autoSliceTask?.cancel()
        autoSliceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self else { return }
            guard self.isAutoSliceEnabled,
                  self.activeDocument?.id == document.id,
                  !self.isSlicing else {
                return
            }
            self.sliceActiveFile(autoTriggered: true)
        }
    }

    func sliceActiveFile(wrapInNav: Bool = true, autoTriggered: Bool = false) {
        guard !isSlicing else { return }
        guard let document = activeDocument else {
            if !autoTriggered { status = "No Active File" }
            return
        }
        guard document.url.pathExtension.lowercased() == "swift" else {
            if !autoTriggered {
                status = "Slice requires a Swift file"
                logLines.append(LogLine(text: "Slice: open a Swift file with a UIViewController or UIView.", source: .system))
                showConsole()
            }
            return
        }

        if document.isDirty {
            _ = saveActiveDocument()
        }

        let fileURL = document.url
        let projectContext: SliceProjectContext?
        if let container, container.kind != .swiftPackage {
            projectContext = SliceProjectContext(
                container: container,
                scheme: selectedScheme,
                derivedDataPath: BuildService().derivedDataPath(for: container),
                simulatorUDID: simulatorStream.selectedUDID
            )
        } else {
            projectContext = nil
        }

        if !autoTriggered {
            isPreviewVisible = true
        }
        isSlicing = true
        status = "Slicing \(fileURL.lastPathComponent)…"
        if !autoTriggered {
            logLines.append(LogLine(text: "Slice: compiling \(fileURL.lastPathComponent)…", source: .system))
        }

        Task { @MainActor in
            defer { isSlicing = false }
            do {
                let result = try await SliceService.slice(
                    fileURL: fileURL,
                    wrapInNav: wrapInNav,
                    project: projectContext
                )
                let shortName = result.className.split(separator: ".").last.map(String.init) ?? result.className
                let totalMs = ((result.compileMs + result.loadMs) * 10).rounded() / 10
                slicePreviewSummary = "\(Int(result.compileMs))ms compile · \(Int(result.loadMs))ms swap"
                status = "Sliced \(shortName) in \(Int(totalMs))ms"
                logLines.append(
                    LogLine(
                        text: "Slice: loaded \(result.kind) \(shortName) (compile \(Int(result.compileMs))ms, swap \(Int(result.loadMs))ms, dlopen \(Int(result.dlopenMs))ms)",
                        source: .system
                    )
                )
            } catch {
                status = autoTriggered ? "Auto-Slice Failed" : "Slice Failed"
                slicePreviewSummary = autoTriggered ? "Syntax/build error" : "Failed"
                if !autoTriggered {
                    logLines.append(LogLine(text: "Slice error: \(error.localizedDescription)", source: .system))
                    showConsole()
                }
            }
        }
    }
}
