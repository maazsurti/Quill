import Foundation
import XcodeProj
import PathKit

struct PackageWorkspace: Sendable {
    let dependencies: [PackageDependency]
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

private struct WorkspaceState: Decodable {
    let object: WorkspaceObject
}

private struct WorkspaceObject: Decodable {
    let dependencies: [WorkspaceDependency]
}

private struct WorkspaceDependency: Decodable {
    let packageRef: WorkspacePackageRef
    let state: WorkspaceDependencyState
    let subpath: String?
}

private struct WorkspacePackageRef: Decodable {
    let identity: String
    let kind: String
    let location: String
    let name: String?
}

private struct WorkspaceDependencyState: Decodable {
    let name: String?
    let path: String?
    let checkoutState: WorkspaceCheckoutState?
}

private struct WorkspaceCheckoutState: Decodable {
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
            return await resolve(container: capturedContainer, derivedDataPath: capturedDerivedData)
        }.value
    }

    static func expandLocalPackages(in workspace: PackageWorkspace, container: XcodeContainer) async -> PackageWorkspace {
        let capturedContainer = container
        let roots = await Task.detached(priority: .utility) {
            localPackageRoots(in: capturedContainer)
        }.value
        let packages = await PackageGraphCache.shared.localPackages(from: roots)
        let remote = workspace.dependencies.filter { !$0.isLocal }
        return PackageWorkspace(
            dependencies: sorted(remote: remote, local: packages, localLoading: false),
            localPackages: packages
        )
    }

    private static func resolve(container: XcodeContainer, derivedDataPath: URL) async -> PackageWorkspace {
        let localPackages = localPackageRoots(in: container)
        return PackageWorkspace(
            dependencies: sorted(
                remote: remoteDependencies(container: container, derivedDataPath: derivedDataPath),
                local: localPackages,
                localLoading: true
            ),
            localPackages: localPackages
        )
    }

    static func placeholders(container: XcodeContainer, derivedDataPath: URL) -> [PackageDependency] {
        return sorted(
            remote: remoteDependencies(container: container, derivedDataPath: derivedDataPath),
            local: localPackageRoots(in: container),
            localLoading: true
        )
    }

    private static func remoteDependencies(container: XcodeContainer, derivedDataPath: URL) -> [PackageDependency] {
        var dependencies: [PackageDependency]
        if let workspace = workspaceState(container: container, derivedDataPath: derivedDataPath) {
            dependencies = workspace.state.object.dependencies.compactMap {
                dependency(from: $0, sourcePackages: workspace.sourcePackages)
            }
        } else {
            dependencies = resolvedPins(for: container).map { pin -> PackageDependency in
                let name = displayName(from: pin.location) ?? pin.identity
                let version = pin.state.version ?? pin.state.branch ?? String(pin.state.revision.prefix(7))
                let checkoutURL = checkout(for: pin, name: name, container: container, derivedDataPath: derivedDataPath)
                return PackageDependency(
                    identity: pin.identity,
                    name: name,
                    version: version,
                    checkoutURL: checkoutURL,
                    isLocal: false,
                    isLoading: checkoutURL == nil
                )
            }
        }
        let known = Set(dependencies.map { $0.identity.lowercased() })
        for location in remotePackageLocations(in: container) {
            let identity = packageIdentity(from: location)
            guard !known.contains(identity) else { continue }
            dependencies.append(PackageDependency(
                identity: identity,
                name: displayName(from: location) ?? identity,
                version: "",
                checkoutURL: nil,
                isLocal: false,
                isLoading: true
            ))
        }
        return dependencies
    }

    static func packageTargets(container: XcodeContainer) -> [PackageTarget] {
        ProjectSigningInfo.projects(in: container).flatMap { projectURL -> [PackageTarget] in
            guard let project = try? XcodeProj(path: Path(projectURL.path)) else { return [] }
            return project.pbxproj.nativeTargets.map {
                PackageTarget(name: $0.name, projectURL: projectURL)
            }
        }
    }

    private static func sorted(
        remote: [PackageDependency],
        local: Set<URL>,
        localLoading: Bool
    ) -> [PackageDependency] {
        let packages = local.map { url in
            PackageDependency(
                identity: url.path,
                name: url.lastPathComponent,
                version: "local",
                checkoutURL: url,
                isLocal: true,
                isLoading: localLoading
            )
        }
        return (remote + packages).sorted { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.identity < rhs.identity
        }
    }

    private static func workspaceState(
        container: XcodeContainer,
        derivedDataPath: URL
    ) -> (state: WorkspaceState, sourcePackages: URL)? {
        for directory in sourcePackageDirectories(container: container, derivedDataPath: derivedDataPath) {
            let url = directory.appendingPathComponent("workspace-state.json")
            guard let data = try? Data(contentsOf: url),
                  let state = try? JSONDecoder().decode(WorkspaceState.self, from: data)
            else { continue }
            return (state, directory)
        }
        return nil
    }

    private static func sourcePackageDirectories(container: XcodeContainer, derivedDataPath: URL) -> [URL] {
        checkoutDirectories(container: container, derivedDataPath: derivedDataPath)
            .map { $0.deletingLastPathComponent() }
    }

    private static func dependency(
        from entry: WorkspaceDependency,
        sourcePackages: URL
    ) -> PackageDependency? {
        let ref = entry.packageRef
        if ref.kind == "fileSystem" {
            return nil
        }
        let name = ref.name ?? ref.identity
        let checkoutState = entry.state.checkoutState
        let version = checkoutState?.version ?? checkoutState?.branch
            ?? checkoutState.map { String($0.revision.prefix(7)) } ?? ""
        let checkoutURL = entry.subpath.map {
            sourcePackages.appendingPathComponent("checkouts").appendingPathComponent($0)
        }
        return PackageDependency(
            identity: ref.identity,
            name: name,
            version: version,
            checkoutURL: checkoutURL,
            isLocal: false,
            isLoading: checkoutURL == nil
        )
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
        guard let name = repositoryName(from: location), !name.isEmpty else { return nil }
        return name
    }

    private static func packageIdentity(from location: String) -> String {
        repositoryName(from: location)?.lowercased() ?? location
    }

    private static func repositoryName(from location: String) -> String? {
        guard let url = URL(string: location) else { return nil }
        var name = url.deletingPathExtension().lastPathComponent
        if name.isEmpty { name = url.lastPathComponent }
        return name.isEmpty ? nil : name
    }

    private static func remotePackageLocations(in container: XcodeContainer) -> [String] {
        ProjectSigningInfo.projects(in: container).flatMap { projectURL -> [String] in
            guard let project = try? XcodeProj(path: Path(projectURL.path)) else { return [] }
            return (project.pbxproj.rootObject?.remotePackages ?? []).compactMap(\.repositoryURL)
        }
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

    private static func localPackageRoots(in container: XcodeContainer) -> Set<URL> {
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
        return result
    }
}

enum PackageOperations {
    struct Outcome: Sendable {
        let succeeded: Bool
        let exitCode: Int32
        let lines: [String]

        static func failure(_ message: String) -> Outcome {
            Outcome(succeeded: false, exitCode: -1, lines: [message])
        }
    }

    static func sourcePackagesPath(derivedDataPath: URL) -> URL {
        derivedDataPath.appendingPathComponent("SourcePackages", isDirectory: true)
    }

    static func resolvedFileURL(container: XcodeContainer) -> URL? {
        switch container.kind {
        case .project:
            container.url
                .appendingPathComponent("project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        case .workspace:
            container.url.appendingPathComponent("xcshareddata/swiftpm/Package.resolved")
        case .swiftPackage:
            container.url.appendingPathComponent("Package.resolved")
        }
    }

    static func resolveCommand(
        container: XcodeContainer,
        scheme: String?,
        derivedDataPath: URL
    ) -> ProcessCommand {
        var arguments = ["-resolvePackageDependencies"]
        arguments.append(contentsOf: container.xcodebuildArguments)
        if let scheme {
            arguments.append(contentsOf: ["-scheme", scheme, "-derivedDataPath", derivedDataPath.path])
        }
        return ProcessCommand("xcodebuild", arguments, in: container.workingDirectory)
    }

    static func resetCaches(derivedDataPath: URL) async -> String? {
        let directory = sourcePackagesPath(derivedDataPath: derivedDataPath)
        guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
        do {
            try FileManager.default.removeItem(at: directory)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func add(
        container: XcodeContainer,
        url: String,
        rule: PackageRule,
        value: String,
        target: PackageTarget
    ) async -> Outcome {
        let repository = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let requirement = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repository.isEmpty, !requirement.isEmpty else {
            return .failure("Enter a repository URL and a (rule.valueTitle.lowercased()).")
        }
        var arguments = ["pkg", "add", repository, rule.flag, requirement, "-P", target.projectURL.path]
        let add = await ProcessService().run(ProcessCommand("xcodeproj", arguments))
        var lines = outputLines(add)
        guard add.succeeded else {
            return Outcome(succeeded: false, exitCode: add.status, lines: lines)
        }
        arguments = ["pkg", "list", "-P", target.projectURL.path]
        let list = await ProcessService().run(ProcessCommand("xcodeproj", arguments))
        guard let identity = packageIdentity(in: outputLines(list), location: repository),
              let product = PackageTarget.productName(for: repository) else {
            lines.append("The package was added. Link it to \(target.name) in the project editor.")
            return Outcome(succeeded: true, exitCode: 0, lines: lines)
        }
        arguments = [
            "pkg", "link", product,
            "--package", identity,
            "--target", target.name,
            "-P", target.projectURL.path,
        ]
        let link = await ProcessService().run(ProcessCommand("xcodeproj", arguments))
        lines.append(contentsOf: outputLines(link))
        if !link.succeeded {
            lines.append("The package was added but \(product) was not linked to \(target.name).")
        }
        return Outcome(succeeded: true, exitCode: 0, lines: lines)
    }

    private static func outputLines(_ result: ProcessResult) -> [String] {
        let text = result.output.isEmpty ? result.errorOutput : result.output
        return text.split(separator: "\n").map(String.init)
    }

    private static func packageIdentity(in lines: [String], location: String) -> String? {
        for line in lines {
            guard line.contains("[remote]"), line.contains(location) else { continue }
            let name = line.split(separator: " ").first.map(String.init)
            if let name, !name.isEmpty { return name }
        }
        return PackageTarget.productName(for: location)?.lowercased()
    }
}

struct PackageRecoverySuggestion: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case resetCaches
        case resolvePackages
    }

    let kind: Kind
    let title: String
    let detail: String
    let actionTitle: String
}

enum PackageIssueAdvisor {
    static func suggest(
        diagnostics: [Diagnostic] = [],
        outputLines: [String] = []
    ) -> PackageRecoverySuggestion? {
        let texts = diagnostics.flatMap { [$0.message] + $0.excerpt } + outputLines
        guard !texts.isEmpty else { return nil }
        let combined = texts.joined(separator: "\n")
        let lowercased = combined.lowercased()

        let missingArtifact = lowercased.contains("does not contain a binary artifact")
            || lowercased.contains("failed extracting")
            || (lowercased.contains("file not found at path:") && lowercased.contains("sourcepackages/artifacts"))
            || (lowercased.contains("file not found at path:") && lowercased.contains(".zip"))

        if missingArtifact {
            let artifact = firstArtifactName(in: texts)
            let detail = if let artifact {
                "\(artifact) was missing or incomplete in SourcePackages/artifacts (often caused by an interrupted or overlapping download). Resetting the package cache and resolving again fetches a clean copy."
            } else {
                "A binary package artifact was missing or incomplete in SourcePackages/artifacts (often caused by an interrupted or overlapping download). Resetting the package cache and resolving again fetches a clean copy."
            }
            return PackageRecoverySuggestion(
                kind: .resetCaches,
                title: "Package artifact missing or corrupted",
                detail: detail,
                actionTitle: "Reset & Resolve"
            )
        }

        let resolutionFailed = lowercased.contains("could not resolve package dependencies")
            || lowercased.contains("resolving package graph failed")
            || lowercased.contains("xcodebuild encountered an error (74)")

        if resolutionFailed {
            return PackageRecoverySuggestion(
                kind: .resetCaches,
                title: "Package resolution failed",
                detail: "Resetting this project's SourcePackages cache and resolving again usually clears stale or interrupted downloads.",
                actionTitle: "Reset & Resolve"
            )
        }

        return nil
    }

    private static func firstArtifactName(in lines: [String]) -> String? {
        for line in lines {
            guard let range = line.range(of: "SourcePackages/artifacts/", options: .caseInsensitive) else {
                continue
            }
            let tail = String(line[range.upperBound...])
            let filename = tail.split(whereSeparator: { $0 == "/" || $0 == " " || $0 == "," || $0 == "'" || $0 == "\"" })
                .map(String.init)
                .first { $0.hasSuffix(".zip") || $0.hasSuffix(".xcframework") }
            if let filename {
                return filename
            }
        }
        return nil
    }
}
