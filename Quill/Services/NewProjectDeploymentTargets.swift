import Foundation

public struct DeploymentTargets: Sendable {
    public let iOS: String
    public let macOS: String
    public let watchOS: String
    public let tvOS: String
    public let visionOS: String

    public static func current() -> DeploymentTargets {
        let developer = developerDirectory()
        return DeploymentTargets(
            iOS: latestVersion(developer: developer, platform: "iPhoneOS", sdk: "iPhoneOS", fallback: "18.0"),
            macOS: latestVersion(developer: developer, platform: "MacOSX", sdk: "MacOSX", fallback: "15.0"),
            watchOS: latestVersion(developer: developer, platform: "WatchOS", sdk: "WatchOS", fallback: "11.0"),
            tvOS: latestVersion(developer: developer, platform: "AppleTVOS", sdk: "AppleTVOS", fallback: "18.0"),
            visionOS: latestVersion(developer: developer, platform: "XROS", sdk: "XROS", fallback: "2.0")
        )
    }

    public func version(for platform: NewProjectPlatform) -> String {
        switch platform {
        case .multiplatform, .iOS: iOS
        case .macOS: macOS
        case .watchOS: watchOS
        case .tvOS: tvOS
        case .visionOS: visionOS
        }
    }

    private static func developerDirectory() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty { return path }
        } catch {}
        return "/Applications/Xcode.app/Contents/Developer"
    }

    private static func latestVersion(developer: String, platform: String, sdk: String, fallback: String) -> String {
        let candidates = [
            "\(developer)/Platforms/\(platform).platform/Developer/SDKs/\(sdk).sdk/SDKSettings.plist",
            "\(developer)/Platforms/\(platform).platform/Developer/SDKs/\(platform).sdk/SDKSettings.plist",
        ]
        for path in candidates {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let defaults = plist["DefaultProperties"] as? [String: Any],
                  let versions = defaults["DEPLOYMENT_TARGET_SUGGESTED_VALUES"] as? [String],
                  let last = versions.last
            else { continue }
            return last
        }
        return fallback
    }
}
