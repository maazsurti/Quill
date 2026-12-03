import Foundation
import XcodeProj
import PathKit

struct ProjectSigningInfo: Sendable {
    enum Mode: Equatable, Sendable {
        case editable
        case generated(String)
        case swiftPackage
    }

    let mode: Mode
    let targets: [SigningTarget]

    var isEditable: Bool { mode == .editable }

    static func load(from container: XcodeContainer?, projectURL: URL) -> ProjectSigningInfo {
        guard let container else {
            return ProjectSigningInfo(mode: .swiftPackage, targets: [])
        }
        let root = container.url.deletingLastPathComponent()
        for name in ["project.yml", "project.yaml", "Project.swift"] {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) {
                return ProjectSigningInfo(mode: .generated(name), targets: targets(in: container))
            }
        }
        return ProjectSigningInfo(mode: .editable, targets: targets(in: container))
    }

    static func projects(in container: XcodeContainer) -> [URL] {
        switch container.kind {
        case .project:
            return [container.url]
        case .workspace:
            let data = container.url.appendingPathComponent("contents.xcworkspacedata")
            guard let text = try? String(contentsOf: data, encoding: .utf8) else { return [] }
            let base = container.url.deletingLastPathComponent()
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
            return result.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    private static func targets(in container: XcodeContainer) -> [SigningTarget] {
        projects(in: container).flatMap { projectURL -> [SigningTarget] in
            do {
                _ = try XcodeProj(path: Path(projectURL.path))
            } catch {
                NSLog("Quill signing: \(projectURL.path) failed: \(error)")
            }
            guard let proj = try? XcodeProj(path: Path(projectURL.path)) else { return [] }
            return proj.pbxproj.nativeTargets.compactMap { target in
                guard let productType = target.productType?.rawValue,
                      SigningTarget.isSignable(productType: productType)
                else { return nil }
                let configurations = target.buildConfigurationList?.buildConfigurations.map(\.name) ?? []
                return SigningTarget(
                    name: target.name,
                    kind: SigningTarget.kind(for: productType, name: target.name),
                    productType: productType,
                    projectURL: projectURL,
                    configurations: configurations
                )
            }
        }
    }
}
