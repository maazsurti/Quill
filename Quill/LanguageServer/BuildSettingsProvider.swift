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
                    switch url.pathExtension.lowercased() {
                    case "swift": swift.append(url)
                    case "m", "mm", "c", "cc", "cpp", "cxx", "metal": clang.append(url)
                    default: break
                    }
                }
            }
            result[target.name] = (swift, clang)
        }
        return result
    }

    static func buildSettings(
        container: XcodeContainer,
        scheme: String,
        destination: Destination,
        derivedDataPath: URL
    ) async -> [[String: Any]] {
        var arguments = container.xcodebuildArguments
        arguments += ["-scheme", scheme]
        arguments += ["-destination", "id=\(destination.id)"]
        arguments += ["-configuration", "Debug"]
        arguments += ["-derivedDataPath", derivedDataPath.path]
        arguments += ["-showBuildSettings", "-json"]
        guard let output = try? await ProcessService().stdout(ProcessCommand("xcodebuild", arguments, in: container.workingDirectory)),
              let data = SchemeService.jsonPayload(from: output),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return array
    }

    static func compileCommands(
        container: XcodeContainer,
        scheme: String,
        destination: Destination,
        derivedDataPath: URL,
        indexStorePath: URL
    ) async -> [CompileCommand]? {
        let raw = await buildSettings(
            container: container,
            scheme: scheme,
            destination: destination,
            derivedDataPath: derivedDataPath
        )
        guard !raw.isEmpty else { return nil }

        var settingsByTarget: [String: [String: String]] = [:]
        for entry in raw {
            guard let name = entry["target"] as? String,
                  let settings = entry["buildSettings"] as? [String: Any] else { continue }
            var casted: [String: String] = settingsByTarget[name] ?? [:]
            for (key, value) in settings {
                if let string = value as? String {
                    casted[key] = string
                } else if let array = value as? [String] {
                    casted[key] = array.joined(separator: " ")
                }
            }
            settingsByTarget[name] = casted
        }

        var sourcesByTarget: [String: (swift: [URL], clang: [URL])] = [:]
        for projectURL in projects(in: container.url) {
            for (name, sources) in targetSources(in: projectURL) {
                var merged = sourcesByTarget[name] ?? (swift: [], clang: [])
                merged.swift += sources.swift
                merged.clang += sources.clang
                sourcesByTarget[name] = merged
            }
        }

        var commands: [CompileCommand] = []
        for (name, settings) in settingsByTarget {
            var settings = settings
            settings["INDEX_STORE_PATH"] = indexStorePath.path
            guard let sources = sourcesByTarget[name] else { continue }
            let directory = settings["PROJECT_DIR"] ?? container.url.deletingLastPathComponent().path
            let swiftFiles = Set(sources.swift).sorted { $0.path < $1.path }
            if !swiftFiles.isEmpty,
               let arguments = CompileCommands.swiftArguments(settings: settings, files: swiftFiles.sorted { $0.path < $1.path }) {
                for file in swiftFiles {
                    commands.append(CompileCommand(
                        file: file.path,
                        directory: directory,
                        arguments: arguments
                    ))
                }
            }
            for file in Set(sources.clang).sorted(by: { $0.path < $1.path }) {
                let language = CompileCommands.clangLanguage(for: file)
                guard let arguments = CompileCommands.clangArguments(settings: settings, file: file, language: language)
                else { continue }
                commands.append(CompileCommand(file: file.path, directory: directory, arguments: arguments))
            }
        }
        return commands.isEmpty ? nil : commands
    }

    static func write(_ commands: [CompileCommand], to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(commands)
        try data.write(to: directory.appendingPathComponent("compile_commands.json"), options: .atomic)
    }
}
