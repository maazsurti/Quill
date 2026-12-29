import Foundation
import XcodeProj
import PathKit

struct TargetBuildInfo: Sendable {
    let name: String
    let settings: [String: String]
    let swiftFiles: [URL]
    let clangFiles: [URL]
}

enum BuildSettingsProvider {
    static func swiftPackage(at root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path)
    }

    static func projects(in container: URL) -> [URL] {
        guard container.pathExtension == "xcworkspace" else { return [container] }
        let data = container.appendingPathComponent("contents.xcworkspacedata")
        guard let text = try? String(contentsOf: data, encoding: .utf8) else { return [] }
        let base = container.deletingLastPathComponent()
        var seen: Set<String> = []
        var result: [URL] = []
        for line in text.split(separator: "\n") {
            guard let range = line.range(of: "location = \"group:") else { continue }
            let rest = line[range.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { continue }
            let relative = String(rest[..<end])
            guard relative.hasSuffix(".xcodeproj") else { continue }
            let url = URL(fileURLWithPath: relative, relativeTo: base).standardizedFileURL
            guard seen.insert(url.path).inserted else { continue }
            result.append(url)
        }
        return result
    }

    static func targetSources(in projectURL: URL) -> [String: (swift: [URL], clang: [URL])] {
        guard let project = try? XcodeProj(path: Path(projectURL.path)) else { return [:] }
        let projectDirectory = projectURL.deletingLastPathComponent()
        var result: [String: (swift: [URL], clang: [URL])] = [:]
        for target in project.pbxproj.nativeTargets {
            var swift: [URL] = []
            var clang: [URL] = []
            for phase in target.buildPhases {
                guard let sources = phase as? PBXSourcesBuildPhase else { continue }
                for buildFile in sources.files ?? [] {
                    guard let file = buildFile.file,
                          file.sourceTree != .sdkRoot,
                          let path = file.path else { continue }
                    let resolved = (try? file.fullPath(sourceRoot: Path(projectDirectory.path)))?.string
                    let url: URL
                    if let resolved, !resolved.isEmpty {
                        url = URL(fileURLWithPath: resolved).standardizedFileURL
                    } else {
                        url = projectDirectory.appendingPathComponent(path).standardizedFileURL
                    }
                    append(url, to: &swift, and: &clang)
                }
            }
            for group in target.fileSystemSynchronizedGroups ?? [] {
                guard let resolved = (try? group.fullPath(sourceRoot: Path(projectDirectory.path)))?.string else { continue }
                let root = URL(fileURLWithPath: resolved).standardizedFileURL
                for url in files(in: root) {
                    append(url, to: &swift, and: &clang)
                }
            }
            var existing = result[target.name] ?? (swift: [], clang: [])
            existing.swift += swift
            existing.clang += clang
            result[target.name] = existing
        }
        return result
    }

    static func files(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            result.append(url.standardizedFileURL)
        }
        return result
    }

    private static func append(_ url: URL, to swift: inout [URL], and clang: inout [URL]) {
        switch url.pathExtension.lowercased() {
        case "swift": swift.append(url)
        case "m", "mm", "c", "cc", "cpp", "cxx", "metal": clang.append(url)
        default: break
        }
    }

    static func hasBuiltProducts(derivedDataPath: URL) -> Bool {
        let products = derivedDataPath.appendingPathComponent("Build/Products", isDirectory: true)
        guard let configurations = try? FileManager.default.contentsOfDirectory(
            at: products,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return false }
        for directory in configurations {
            if let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ), !items.isEmpty {
                return true
            }
        }
        return false
    }

    static func buildSettings(
        container: XcodeContainer,
        scheme: String,
        destination: Destination?,
        derivedDataPath: URL
    ) async -> [[String: Any]] {
        await buildSettings(
            container: container,
            selection: ["-scheme", scheme],
            destination: destination,
            derivedDataPath: derivedDataPath
        )
    }

    private static func buildSettings(
        container: XcodeContainer,
        selection: [String],
        destination: Destination?,
        derivedDataPath: URL,
        sdk: String? = nil
    ) async -> [[String: Any]] {
        var base = container.xcodebuildArguments
        base += selection
        base += ["-configuration", "Debug"]
        if selection.contains("-scheme") {
            base += ["-derivedDataPath", derivedDataPath.path]
        } else if let sdk, !sdk.isEmpty {
            base += ["-sdk", sdk]
        }
        base += ["-disableAutomaticPackageResolution", "-showBuildSettings", "-json"]
        if selection.contains("-scheme") {
            if let destination {
                var arguments = base
                let value = destination.kind == .macOS ? "platform=macOS" : "id=\(destination.id)"
                arguments.insert(contentsOf: ["-destination", value], at: base.count - 2)
                if let settings = await runSettings(arguments, container: container), !settings.isEmpty {
                    return settings
                }
            }
            var generic = base
            generic.insert(contentsOf: ["-destination", "generic/platform=iOS Simulator"], at: base.count - 2)
            if let settings = await runSettings(generic, container: container), !settings.isEmpty {
                return settings
            }
        }
        return await runSettings(base, container: container) ?? []
    }

    private static func runSettings(_ arguments: [String], container: XcodeContainer) async -> [[String: Any]]? {
        guard let output = try? await ProcessService().stdout(ProcessCommand("xcodebuild", arguments, in: container.workingDirectory)),
              let data = SchemeService.jsonPayload(from: output),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return nil }
        return array
    }

    static func compileCommands(
        container: XcodeContainer,
        scheme: String,
        destination: Destination?,
        derivedDataPath: URL
    ) async -> [CompileCommand]? {
        var sourcesByTarget: [String: (swift: [URL], clang: [URL])] = [:]
        for projectURL in projects(in: container.url) {
            for (name, sources) in targetSources(in: projectURL) {
                var merged = sourcesByTarget[name] ?? (swift: [], clang: [])
                merged.swift += sources.swift
                merged.clang += sources.clang
                sourcesByTarget[name] = merged
            }
        }

        var settingsByTarget: [String: [String: String]] = [:]
        var primarySettings: [String: String]?
        let derivedPath = derivedDataPath.standardizedFileURL.path
        func merge(_ entries: [[String: Any]], onlyMissing: Bool = false) {
            for entry in entries {
                guard let name = entry["target"] as? String,
                      let settings = entry["buildSettings"] as? [String: Any] else { continue }
                if onlyMissing, settingsByTarget[name] != nil { continue }
                var casted: [String: String] = settingsByTarget[name] ?? [:]
                for (key, value) in settings {
                    if let string = value as? String {
                        casted[key] = string
                    } else if let array = value as? [String] {
                        casted[key] = array.joined(separator: "\n")
                    }
                }
                if !onlyMissing, primarySettings == nil {
                    primarySettings = casted
                }
                if onlyMissing,
                   let primary = primarySettings,
                   !(casted["BUILT_PRODUCTS_DIR"] ?? "").hasPrefix(derivedPath) {
                    for key in [
                        "SDKROOT",
                        "PLATFORM_NAME",
                        "EFFECTIVE_PLATFORM_NAME",
                        "BUILT_PRODUCTS_DIR",
                        "CONFIGURATION_BUILD_DIR",
                        "GENERATED_MODULEMAP_DIR",
                    ] {
                        if let value = primary[key], !value.isEmpty {
                            casted[key] = value
                        }
                    }
                    if let primaryFrameworks = primary["FRAMEWORK_SEARCH_PATHS"], !primaryFrameworks.isEmpty {
                        casted["FRAMEWORK_SEARCH_PATHS"] = primaryFrameworks
                    }
                }
                settingsByTarget[name] = casted
            }
        }
        merge(await buildSettings(
            container: container,
            scheme: scheme,
            destination: destination,
            derivedDataPath: derivedDataPath
        ))

        var missing: [String] = []
        for (name, sources) in sourcesByTarget where settingsByTarget[name] == nil {
            if !sources.swift.isEmpty || !sources.clang.isEmpty {
                missing.append(name)
            }
        }
        if !missing.isEmpty {
            merge(await buildSettings(
                container: container,
                selection: ["-alltargets"],
                destination: destination,
                derivedDataPath: derivedDataPath,
                sdk: primarySettings?["PLATFORM_NAME"]
            ), onlyMissing: true)
        }
        guard !settingsByTarget.isEmpty else { return nil }

        let rootPath = container.rootURL.standardizedFileURL.path
        let resolvedRootPath = URL(fileURLWithPath: rootPath).resolvingSymlinksInPath().path
        func normalize(_ url: URL) -> URL {
            let path = url.standardizedFileURL.path
            if path.hasPrefix(rootPath + "/") { return url }
            let resolvedPath = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            guard resolvedPath.hasPrefix(resolvedRootPath + "/") else { return url }
            return URL(fileURLWithPath: rootPath + resolvedPath.dropFirst(resolvedRootPath.count))
        }

        var commands: [CompileCommand] = []
        for (name, settings) in settingsByTarget {
            var settings = settings
            let sources = sourcesByTarget[name] ?? (swift: [], clang: [])
            let generated = generatedSwiftFiles(settings: settings)
            let swiftFiles = Set((sources.swift + generated).map(normalize)).sorted { $0.path < $1.path }
            var searchPaths = productDirectories(settings: settings, derivedDataPath: derivedDataPath)
            if let packageFrameworks = packageFrameworksDirectory(settings: settings) {
                searchPaths.append(packageFrameworks.path)
            }
            settings["INDEX_STORE_PATH"] = indexStorePath(settings: settings, derivedDataPath: derivedDataPath).path
            searchPaths += paths(settings["SWIFT_INCLUDE_PATHS"])
            let directory = settings["PROJECT_DIR"] ?? container.url.deletingLastPathComponent().path
            let modules = clangModuleSupport(settings: settings)
            if !swiftFiles.isEmpty,
               let arguments = CompileCommands.swiftArguments(
                   settings: settings,
                   files: swiftFiles,
                   searchPaths: Array(Set(searchPaths)).sorted(),
                   clangIncludes: modules.includes,
                   moduleMaps: modules.maps
               ) {
                for file in swiftFiles {
                    commands.append(CompileCommand(
                        file: file.path,
                        directory: directory,
                        arguments: arguments
                    ))
                }
            }
            for file in Set(sources.clang.map(normalize)).sorted(by: { $0.path < $1.path }) {
                let language = CompileCommands.clangLanguage(for: file)
                guard let arguments = CompileCommands.clangArguments(
                    settings: settings,
                    file: file,
                    language: language,
                    clangIncludes: modules.includes,
                    moduleMaps: modules.maps
                ) else { continue }
                commands.append(CompileCommand(file: file.path, directory: directory, arguments: arguments))
            }
        }
        return commands.isEmpty ? nil : commands
    }

    static func packageFrameworksDirectory(settings: [String: String]) -> URL? {
        guard let products = settings["BUILT_PRODUCTS_DIR"], !products.isEmpty else { return nil }
        let directory = URL(fileURLWithPath: products, isDirectory: true)
            .appendingPathComponent("PackageFrameworks", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
        return directory
    }

    static func clangModuleSupport(settings: [String: String]) -> (maps: [URL], includes: [String]) {
        guard let directory = settings["GENERATED_MODULEMAP_DIR"], !directory.isEmpty else {
            return ([], [])
        }
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path) else { return ([], []) }
        let maps = files(in: root).filter { $0.pathExtension.lowercased() == "modulemap" }
        var includes: Set<String> = [root.path]
        if let products = settings["BUILT_PRODUCTS_DIR"], !products.isEmpty {
            includes.insert(URL(fileURLWithPath: products, isDirectory: true).appendingPathComponent("include").path)
        }
        for map in maps {
            includes.insert(map.deletingLastPathComponent().path)
            guard let text = try? String(contentsOf: map, encoding: .utf8) else { continue }
            for header in headerPaths(in: text) {
                let headerURL: URL
                if header.hasPrefix("/") {
                    headerURL = URL(fileURLWithPath: header)
                } else {
                    headerURL = map.deletingLastPathComponent().appendingPathComponent(header)
                }
                if let include = includeRoot(for: headerURL) {
                    includes.insert(include.path)
                }
            }
        }
        return (maps, includes.sorted())
    }

    private static func headerPaths(in moduleMap: String) -> [String] {
        var result: [String] = []
        for line in moduleMap.split(separator: "\n") {
            guard let start = line.range(of: "header \""),
                  let end = line[start.upperBound...].firstIndex(of: "\"") else { continue }
            result.append(String(line[start.upperBound..<end]))
        }
        return result
    }

    private static func includeRoot(for header: URL) -> URL? {
        var current = header.deletingLastPathComponent()
        var fallback = current
        while current.path != "/" {
            let name = current.lastPathComponent
            if name == "include" || name == "Public" || name == "spm_headers" {
                return current
            }
            fallback = current
            current.deleteLastPathComponent()
        }
        return fallback
    }

    static func generatedSwiftFiles(settings: [String: String]) -> [URL] {
        guard let directory = settings["DERIVED_SOURCES_DIR"], !directory.isEmpty else { return [] }
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return files(in: root).filter { $0.pathExtension.lowercased() == "swift" }
    }

    static func productDirectories(settings: [String: String], derivedDataPath: URL) -> [String] {
        var result: [String] = []
        if let products = settings["BUILT_PRODUCTS_DIR"], !products.isEmpty {
            result.append(products)
        }
        result += paths(settings["FRAMEWORK_SEARCH_PATHS"])
        let products = derivedDataPath.appendingPathComponent("Build/Products", isDirectory: true)
        let name = (settings["CONFIGURATION"] ?? "Debug") + (settings["EFFECTIVE_PLATFORM_NAME"] ?? "")
        result.append(products.appendingPathComponent(name, isDirectory: true).path)
        return Array(Set(result)).filter { FileManager.default.fileExists(atPath: $0) }
    }

    static func indexStorePath(settings: [String: String], derivedDataPath: URL) -> URL {
        var candidates: [URL] = []
        if let products = settings["BUILT_PRODUCTS_DIR"], !products.isEmpty {
            let derived = URL(fileURLWithPath: products, isDirectory: true)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            candidates.append(derived.appendingPathComponent("Index.noindex/DataStore", isDirectory: true))
        }
        let fallback = derivedDataPath.appendingPathComponent("Index.noindex/DataStore", isDirectory: true)
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) } ?? fallback
    }

    static func paths(_ value: String?) -> [String] {
        CompileCommands.paths(value)
    }

    static func write(_ commands: [CompileCommand], to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(commands)
        try data.write(to: directory.appendingPathComponent("compile_commands.json"), options: .atomic)
    }
}
