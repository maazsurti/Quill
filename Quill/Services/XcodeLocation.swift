import AppKit
import Foundation

enum XcodeLocation {
    static let developerDirectory: URL? = {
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
                return nil
            }
        }
        return URL(fileURLWithPath: developer).standardizedFileURL
    }()

    static let contents: URL? = {
        guard let developerDirectory else { return nil }
        var url = developerDirectory
        while url.path != "/" && url.lastPathComponent != "Contents" {
            url = url.deletingLastPathComponent()
        }
        return url.lastPathComponent == "Contents" ? url : nil
    }()
}
