import AppKit
import UniformTypeIdentifiers

enum ProjectPanel {
    @MainActor
    static func chooseProject() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Open Project"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false

        var types: [UTType] = [.folder]
        for ext in ["xcodeproj", "xcworkspace"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        panel.allowedContentTypes = types

        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    static func chooseDirectory(startingAt url: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose Location"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let url {
            panel.directoryURL = url
        }
        return panel.runModal() == .OK ? panel.url : nil
    }
}
