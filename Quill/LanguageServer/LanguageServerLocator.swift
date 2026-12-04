import AppKit
import Foundation
import QuillLanguageServer

enum LanguageServerLocator {
    static var sourceKitPath: String {
        let developer: String
        if let override = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !override.isEmpty {
            developer = override
        } else {
            let linked = URL(fileURLWithPath: "/var/db/xcode_select_link").resolvingSymlinksInPath().path
            if FileManager.default.fileExists(atPath: linked) {
                developer = linked
            } else if let xcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") {
                developer = xcode.appendingPathComponent("Contents/Developer").path
            } else {
                return ""
            }
        }
        let manager = FileManager.default
        let candidates = [
            developer + "/usr/bin/sourcekit-lsp",
            developer + "/Toolchains/XcodeDefault.xctoolchain/usr/bin/sourcekit-lsp"
        ]
        return candidates.first { manager.isExecutableFile(atPath: $0) } ?? ""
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
