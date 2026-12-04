import Foundation
import QuillLanguageServer

enum LanguageServerLocator {
    static var sourceKitPath: String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["--find", "sourcekit-lsp"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            return ""
        }
    }

    static func executable(for spec: ServerSpec) -> URL? {
        if spec.isSourceKit {
            let path = sourceKitPath
            guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        }
        for tool in spec.executableCandidates {
            if let path = which(tool) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    static func spec(for url: URL) -> (spec: ServerSpec, executable: URL)? {
        spec(forURL: url, language: nil)
    }

    static func spec(forURL url: URL, language: String?) -> (spec: ServerSpec, executable: URL)? {
        let languageID = language ?? ServerSpec.languageID(for: url)
        for spec in ServerSpec.registry where spec.languageIDs.contains(languageID) {
            if let executable = executable(for: spec) {
                return (spec, executable)
            }
        }
        return nil
    }

    static func which(_ tool: String) -> String? {
        guard !tool.isEmpty else { return nil }
        let path = ProcessInfo.processInfo.environment["PATH"]
            ?? "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        for directory in path.split(separator: ":") {
            let candidate = String(directory) + "/" + tool
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}
