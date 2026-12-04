import Foundation
import XcodeProj
import PathKit

struct PackageWorkspace: Sendable {
    let remote: [PackageDependency]
    let localPackages: Set<URL>
}

private struct ResolvedPackages: Decodable {
    let pins: [ResolvedPin]
}

private struct ResolvedPin: Decodable {
    let identity: String
    let location: String
    let state: ResolvedState
}

private struct ResolvedState: Decodable {
    let revision: String
    let version: String?
    let branch: String?
}

private struct DumpedPackage: Decodable {
    let dependencies: [DumpedDependency]
}

private struct DumpedDependency: Decodable {
    let fileSystem: [DumpedFileSystem]?
}

private struct DumpedFileSystem: Decodable {
    let path: String
}

actor PackageGraphCache {
    static let shared = PackageGraphCache()

    private var directDependencies: [URL: Set<URL>] = [:]

    func localPackages(from roots: Set<URL>) async -> Set<URL> {
        var visited: Set<URL> = []
        var pending = Array(roots)
        while let current = pending.popLast() {
            let package = current.resolvingSymlinksInPath()
            guard visited.insert(package).inserted else { continue }
            for dependency in await dependencies(of: package) where !visited.contains(dependency) {
                pending.append(dependency)
            }
        }
        return visited
    }

    private func dependencies(of package: URL) async -> Set<URL> {
        if let cached = directDependencies[package] { return cached }
        let result = await Task.detached(priority: .utility) {
            Self.readDependencies(of: package)
        }.value
        directDependencies[package] = result
        return result
    }

    nonisolated private static func readDependencies(of package: URL) -> Set<URL> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        process.arguments = ["package", "dump-package", "--package-path", package.path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard let dumped = try? JSONDecoder().decode(DumpedPackage.self, from: data) else { return [] }
        var result: Set<URL> = []
        for dependency in dumped.dependencies {
            for fileSystem in dependency.fileSystem ?? [] {
                let url = URL(fileURLWithPath: fileSystem.path).resolvingSymlinksInPath()
                if FileManager.default.fileExists(atPath: url.appendingPathComponent("Package.swift").path) {
                    result.insert(url)
                }
            }
        }
        return result
    }
}

enum PackageDependencyLoader {
    static func load(container: XcodeContainer, derivedDataPath: URL) async -> PackageWorkspace {
        let capturedContainer = container
        let capturedDerivedData = derivedDataPath
        return await Task.detached(priority: .utility) {
            XcodePackageIcon.shared.preload()
            return await resolve(container: capturedContainer, derivedDataPath: capturedDerivedData)
        }.value
    }

    private static func resolve(container: XcodeContainer, derivedDataPath: URL) async -> PackageWorkspace {
        let remote = resolvedPins(for: container).map { pin -> PackageDependency in
            let name = displayName(from: pin.location) ?? pin.identity
            let version = pin.state.version ?? pin.state.branch ?? String(pin.state.revision.prefix(7))
            return PackageDependency(
                identity: pin.identity,
                name: name,
                version: version,
                checkoutURL: checkout(for: pin, name: name, container: container, derivedDataPath: derivedDataPath)
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return PackageWorkspace(remote: remote, localPackages: await localPackages(in: container))
    }

    private static func resolvedPins(for container: XcodeContainer) -> [ResolvedPin] {
        let relativePath: String
        switch container.kind {
        case .project:
            relativePath = "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        case .workspace:
            relativePath = "xcshareddata/swiftpm/Package.resolved"
        case .swiftPackage:
            return []
        }
        let url = container.url.appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url),
              let resolved = try? JSONDecoder().decode(ResolvedPackages.self, from: data)
        else { return [] }
        return resolved.pins
    }

    private static func displayName(from location: String) -> String? {
        guard let url = URL(string: location) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return name.isEmpty ? nil : name
    }

    private static func checkout(
        for pin: ResolvedPin,
        name: String,
        container: XcodeContainer,
        derivedDataPath: URL
    ) -> URL? {
        let candidates = [name, pin.identity, name.lowercased(), pin.identity.lowercased()]
        for directory in checkoutDirectories(container: container, derivedDataPath: derivedDataPath) {
            for candidate in candidates {
                let url = directory.appendingPathComponent(candidate).standardizedFileURL
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    return url
                }
            }
        }
        return nil
    }

    private static func checkoutDirectories(container: XcodeContainer, derivedDataPath: URL) -> [URL] {
        var result = [derivedDataPath.appendingPathComponent("SourcePackages/checkouts")]
        let xcodeDerivedData = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: xcodeDerivedData.path)) ?? []
        let matches = names
            .filter { $0.hasPrefix(container.name + "-") }
            .compactMap { name -> (url: URL, date: Date)? in
                let url = xcodeDerivedData
                    .appendingPathComponent(name)
                    .appendingPathComponent("SourcePackages/checkouts")
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                guard attributes?[.type] as? FileAttributeType == .typeDirectory else { return nil }
                return (url, attributes?[.modificationDate] as? Date ?? .distantPast)
            }
            .sorted { $0.date > $1.date }
            .map { $0.url }
        result.append(contentsOf: matches)
        return result
    }

    private static func localPackages(in container: XcodeContainer) async -> Set<URL> {
        var result: Set<URL> = []
        for projectURL in ProjectSigningInfo.projects(in: container) {
            guard let project = try? XcodeProj(path: Path(projectURL.path)) else { continue }
            let base = projectURL.deletingLastPathComponent()
            for reference in project.pbxproj.rootObject?.localPackages ?? [] {
                let relative = reference.relativePath
                let url: URL
                if relative.hasPrefix("/") {
                    url = URL(fileURLWithPath: relative)
                } else if relative.hasPrefix("~") {
                    url = URL(fileURLWithPath: NSString(string: relative).expandingTildeInPath)
                } else {
                    url = base.appendingPathComponent(relative)
                }
                let standardized = url.standardizedFileURL
                if FileManager.default.fileExists(atPath: standardized.appendingPathComponent("Package.swift").path) {
                    result.insert(standardized.resolvingSymlinksInPath())
                }
            }
        }
        return await PackageGraphCache.shared.localPackages(from: result)
    }
}
