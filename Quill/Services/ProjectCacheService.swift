import AppKit
import CryptoKit
import Foundation

struct CachedDestination: Codable, Sendable {
    let id: String
    let name: String
    let kind: String
    let platform: String
    let osVersion: String
    let isBooted: Bool

    init(_ destination: Destination) {
        id = destination.id
        name = destination.name
        kind = Self.key(for: destination.kind)
        platform = destination.platform.rawValue
        osVersion = destination.osVersion
        isBooted = destination.isBooted
    }

    var destination: Destination? {
        guard let kind = Self.destinationKind(for: kind),
              let platform = Destination.Platform(rawValue: platform) else { return nil }
        return Destination(
            id: id,
            name: name,
            kind: kind,
            platform: platform,
            osVersion: osVersion,
            isBooted: isBooted
        )
    }

    private static func key(for kind: Destination.Kind) -> String {
        switch kind {
        case .simulator: return "simulator"
        case .device: return "device"
        case .macOS: return "macOS"
        }
    }

    private static func destinationKind(for key: String) -> Destination.Kind? {
        switch key {
        case "simulator": return .simulator
        case "device": return .device
        case "macOS": return .macOS
        default: return nil
        }
    }
}

struct ProjectCache: Codable, Sendable {
    var schemes: [String] = []
    var hiddenSchemes: [String] = []
    var schemeKinds: [String: String] = [:]
    var selectedScheme: String?
    var destinations: [CachedDestination] = []
    var selectedDestinationID: String?
    var iconFiles: [String: String] = [:]
}

enum ProjectCacheService {
    static func placeholderDestination(id: String) -> Destination {
        if id == "macOS" {
            return Destination(id: id, name: "My Mac", kind: .macOS, platform: .macOS, osVersion: "", isBooted: true)
        }
        if UUID(uuidString: id) != nil {
            return Destination(id: id, name: "Simulator", kind: .simulator, platform: .iOS, osVersion: "", isBooted: true)
        }
        return Destination(id: id, name: "Device", kind: .device, platform: .iOS, osVersion: "", isBooted: true)
    }

    static func load(for container: XcodeContainer) -> ProjectCache? {
        guard let data = try? Data(contentsOf: file(for: container)) else { return nil }
        return try? JSONDecoder().decode(ProjectCache.self, from: data)
    }

    static func save(_ cache: ProjectCache, for container: XcodeContainer) {
        let directory = Self.directory(for: container)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: file(for: container), options: .atomic)
    }

    static func kindKey(for kind: SchemeKind) -> String {
        switch kind {
        case let .application(platform): return "application.\(platformKey(platform))"
        case .appClip: return "appClip"
        case .watchApplication: return "watchApplication"
        case .appExtension: return "appExtension"
        case .widgetExtension: return "widgetExtension"
        case .framework: return "framework"
        case .staticLibrary: return "staticLibrary"
        case .dynamicLibrary: return "dynamicLibrary"
        case .commandLineTool: return "commandLineTool"
        case .unitTests: return "unitTests"
        case .uiTests: return "uiTests"
        case .aggregate: return "aggregate"
        case .package: return "package"
        case .other: return "other"
        }
    }

    static func kind(for key: String) -> SchemeKind {
        if key.hasPrefix("application.") {
            return .application(platform(String(key.dropFirst("application.".count))))
        }
        switch key {
        case "appClip": return .appClip
        case "watchApplication": return .watchApplication
        case "appExtension": return .appExtension
        case "widgetExtension": return .widgetExtension
        case "framework": return .framework
        case "staticLibrary": return .staticLibrary
        case "dynamicLibrary": return .dynamicLibrary
        case "commandLineTool": return .commandLineTool
        case "unitTests": return .unitTests
        case "uiTests": return .uiTests
        case "aggregate": return .aggregate
        case "package": return .package
        default: return .other
        }
    }

    static func writeIcon(_ image: NSImage, scheme: String, for container: XcodeContainer) -> String? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        let directory = Self.directory(for: container)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = iconFileName(for: scheme, container: container)
        guard (try? png.write(to: directory.appendingPathComponent(name), options: .atomic)) != nil else {
            return nil
        }
        return name
    }

    static func icon(named name: String?, for container: XcodeContainer) -> NSImage? {
        guard let name else { return nil }
        return NSImage(contentsOf: Self.directory(for: container).appendingPathComponent(name))
    }

    private static func iconFileName(for scheme: String, container: XcodeContainer) -> String {
        let cleaned = scheme.replacingOccurrences(
            of: "[^A-Za-z0-9._-]",
            with: "-",
            options: .regularExpression
        )
        let digest = SHA256.hash(data: Data(scheme.utf8)).prefix(4)
            .map { String(format: "%02x", $0) }.joined()
        return "\(key(for: container))-\(cleaned.prefix(40))-\(digest).png"
    }

    private static func file(for container: XcodeContainer) -> URL {
        directory(for: container).appendingPathComponent("cache.json")
    }

    private static func directory(for container: XcodeContainer) -> URL {
        BuildService.applicationSupportDirectory
            .appendingPathComponent("ProjectCache", isDirectory: true)
            .appendingPathComponent(key(for: container), isDirectory: true)
    }

    private static func key(for container: XcodeContainer) -> String {
        SHA256.hash(data: Data(container.url.standardizedFileURL.path.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    private static func platformKey(_ platform: SchemeKind.Platform) -> String {
        switch platform {
        case .iOS: return "iOS"
        case .macOS: return "macOS"
        case .tvOS: return "tvOS"
        case .visionOS: return "visionOS"
        case .watchOS: return "watchOS"
        }
    }

    private static func platform(_ key: String) -> SchemeKind.Platform {
        switch key {
        case "macOS": return .macOS
        case "tvOS": return .tvOS
        case "visionOS": return .visionOS
        case "watchOS": return .watchOS
        default: return .iOS
        }
    }
}
