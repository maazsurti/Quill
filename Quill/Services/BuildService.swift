import Foundation
import CryptoKit

public struct AppProduct: Sendable {
    public let appURL: URL
    public let bundleIdentifier: String
    public let executableName: String

    public init(appURL: URL, bundleIdentifier: String, executableName: String) {
        self.appURL = appURL
        self.bundleIdentifier = bundleIdentifier
        self.executableName = executableName
    }
}

public enum BuildServiceError: Error, LocalizedError, Sendable {
    case noAppProduct(String)

    public var errorDescription: String? {
        switch self {
        case let .noAppProduct(detail):
            "The build produced no app bundle. \(detail)"
        }
    }
}

public struct BuildKey: Sendable {
    public let url: URL
    public let keyID: String
    public let issuerID: String

    public init(url: URL, keyID: String, issuerID: String) {
        self.url = url
        self.keyID = keyID
        self.issuerID = issuerID
    }
}

public struct BuildService: Sendable {
    public var buildKey: BuildKey?

    public init(buildKey: BuildKey? = nil) {
        self.buildKey = buildKey
    }

    public func derivedDataPath(for container: XcodeContainer) -> URL {
        let digest = SHA256.hash(data: Data(container.url.standardizedFileURL.path.utf8))
            .prefix(4)
            .map { String(format: "%02x", $0) }
            .joined()
        let base = BuildService.applicationSupportDirectory
        return base
            .appendingPathComponent("DerivedData", isDirectory: true)
            .appendingPathComponent("\(container.name)-\(digest)", isDirectory: true)
    }

    static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let identifier = Bundle.main.bundleIdentifier ?? ""
        let isE2E = identifier == "app.quill.Quill.e2e" || identifier.hasPrefix("app.quill.Quill.e2e.")
        let folder = isE2E ? identifier : "Quill"
        return base.appendingPathComponent(folder, isDirectory: true)
    }

    public func build(
        container: XcodeContainer,
        scheme: String,
        destination: Destination,
        resultBundle: URL
    ) -> (AsyncStream<ProcessOutput>, ProcessHandle) {
        let arguments = commandArguments(
            container: container,
            scheme: scheme,
            destination: destination,
            extra: ["-resultBundlePath", resultBundle.path, "build"]
        )
        return ProcessService().stream(ProcessCommand("xcodebuild", arguments, in: container.workingDirectory))
    }

    public func test(
        container: XcodeContainer,
        scheme: String,
        destination: Destination,
        resultBundle: URL
    ) -> (AsyncStream<ProcessOutput>, ProcessHandle) {
        let arguments = commandArguments(
            container: container,
            scheme: scheme,
            destination: destination,
            extra: ["-resultBundlePath", resultBundle.path, "test"]
        )
        return ProcessService().stream(ProcessCommand("xcodebuild", arguments, in: container.workingDirectory))
    }

    func testSummary(resultBundle: URL) async -> TestResultsSummaryDTO? {
        guard FileManager.default.fileExists(atPath: resultBundle.path) else {
            return nil
        }
        let command = ProcessCommand(
            "xcresulttool",
            ["get", "test-results", "summary", "--path", resultBundle.path, "--compact"]
        )
        guard let output = try? await ProcessService().stdout(command),
              let data = output.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(TestResultsSummaryDTO.self, from: data)
    }

    public func buildIssues(resultBundle: URL) async -> [Diagnostic]? {
        guard FileManager.default.fileExists(atPath: resultBundle.path) else {
            return nil
        }
        let command = ProcessCommand(
            "xcresulttool",
            ["get", "build-results", "--path", resultBundle.path, "--compact"]
        )
        guard let output = try? await ProcessService().stdout(command),
              let data = output.data(using: .utf8),
              let results = try? JSONDecoder().decode(BuildResultsResponseDTO.self, from: data) else {
            return nil
        }
        return results.convertToPlain()
    }

    public func clean(
        container: XcodeContainer,
        scheme: String,
        destination: Destination
    ) -> (AsyncStream<ProcessOutput>, ProcessHandle) {
        let arguments = commandArguments(
            container: container,
            scheme: scheme,
            destination: destination,
            extra: ["clean"]
        )
        return ProcessService().stream(ProcessCommand("xcodebuild", arguments, in: container.workingDirectory))
    }

    public func appProduct(
        container: XcodeContainer,
        scheme: String,
        destination: Destination
    ) async throws -> AppProduct {
        let arguments = commandArguments(
            container: container,
            scheme: scheme,
            destination: destination,
            extra: ["-showBuildSettings", "-json"]
        )
        let output = try await ProcessService().stdout(ProcessCommand("xcodebuild", arguments, in: container.workingDirectory))
        guard let data = SchemeService.jsonPayload(from: output) else {
            throw BuildServiceError.noAppProduct(String(output.suffix(400)))
        }

        struct Entry: Decodable {
            let buildSettings: [String: String]
        }

        let entries = try JSONDecoder().decode([Entry].self, from: data)
        guard let settings = entries
            .map(\.buildSettings)
            .first(where: { $0["WRAPPER_EXTENSION"] == "app" }),
            let buildDirectory = settings["TARGET_BUILD_DIR"],
            let wrapperName = settings["WRAPPER_NAME"]
        else {
            throw BuildServiceError.noAppProduct("No build settings entry has WRAPPER_EXTENSION == app.")
        }

        let appURL = URL(fileURLWithPath: buildDirectory, isDirectory: true)
            .appendingPathComponent(wrapperName, isDirectory: true)

        let plistURL = appURL.appendingPathComponent("Info.plist")
        let plist = (try? Data(contentsOf: plistURL))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let bundleIdentifier = settings["PRODUCT_BUNDLE_IDENTIFIER"]
            ?? plist?["CFBundleIdentifier"] as? String
            ?? ""
        let executableName = settings["EXECUTABLE_NAME"]
            ?? plist?["CFBundleExecutable"] as? String
            ?? appURL.deletingPathExtension().lastPathComponent

        return AppProduct(
            appURL: appURL,
            bundleIdentifier: bundleIdentifier,
            executableName: executableName
        )
    }

    func commandArguments(
        container: XcodeContainer,
        scheme: String,
        destination: Destination,
        extra: [String]
    ) -> [String] {
        var arguments = container.xcodebuildArguments
        arguments.append(contentsOf: ["-scheme", scheme])
        if destination.kind == .macOS {
            arguments.append(contentsOf: ["-destination", "platform=macOS"])
        } else {
            arguments.append(contentsOf: ["-destination", "id=\(destination.id)"])
        }
        arguments.append(contentsOf: ["-configuration", "Debug"])
        arguments.append(contentsOf: ["-derivedDataPath", derivedDataPath(for: container).path])
        arguments.append("COMPILER_INDEX_STORE_ENABLE=YES")
        if destination.kind == .device {
            arguments.append("-allowProvisioningUpdates")
        }
        if let buildKey {
            arguments.append(contentsOf: [
                "-authenticationKeyPath", buildKey.url.path,
                "-authenticationKeyID", buildKey.keyID,
                "-authenticationKeyIssuerID", buildKey.issuerID,
            ])
        }
        arguments.append(contentsOf: extra)
        return arguments
    }
}
