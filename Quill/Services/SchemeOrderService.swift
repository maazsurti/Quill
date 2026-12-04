import Foundation
import XcodeProj
import PathKit

enum SchemeOrderService {
    struct Result: Sendable {
        let schemes: [String]
        let hidden: Set<String>
    }

    private struct State {
        let order: Int?
        let shown: Bool
    }

    static func apply(_ schemes: [String], for container: XcodeContainer) -> Result {
        let states = state(for: container)
        let positions = Dictionary(uniqueKeysWithValues: schemes.enumerated().map { ($0.element, $0.offset) })
        let visible = schemes.filter { states[$0]?.shown ?? true }
        let ordered = visible.sorted { lhs, rhs in
            switch (states[lhs]?.order, states[rhs]?.order) {
            case let (l?, r?):
                if l != r { return l < r }
                return positions[lhs, default: 0] < positions[rhs, default: 0]
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return positions[lhs, default: 0] < positions[rhs, default: 0]
            }
        }
        let hidden = Set(schemes.filter { states[$0]?.shown == false })
        return Result(schemes: ordered, hidden: hidden)
    }

    private static func state(for container: XcodeContainer) -> [String: State] {
        var result: [String: State] = [:]
        for plist in plists(for: container) {
            for (name, state) in read(plist) where result[name] == nil {
                result[name] = state
            }
        }
        return result
    }

    private static func plists(for container: XcodeContainer) -> [URL] {
        let user = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
        var urls: [URL] = []
        let userData = "xcuserdata/" + user + ".xcuserdatad/xcschemes/xcschememanagement.plist"
        switch container.kind {
        case .project, .workspace:
            urls.append(container.url.appendingPathComponent(userData))
        case .swiftPackage:
            urls.append(container.url.appendingPathComponent(".swiftpm/xcode/" + userData))
        }
        let manager = FileManager.default
        for project in ProjectSigningInfo.projects(in: container) {
            guard let projectFile = try? XcodeProj(path: Path(project.path)) else { continue }
            for package in projectFile.pbxproj.rootObject?.localPackages ?? [] {
                let root = URL(fileURLWithPath: package.relativePath, relativeTo: project.deletingLastPathComponent())
                urls.append(root.appendingPathComponent(".swiftpm/xcode/" + userData))
            }
        }
        return urls.filter { manager.fileExists(atPath: $0.path) }
    }

    private static func read(_ url: URL) -> [String: State] {
        guard let plist = NSDictionary(contentsOf: url) as? [String: Any],
              let userState = plist["SchemeUserState"] as? [String: Any]
        else { return [:] }
        var result: [String: State] = [:]
        for (key, value) in userState {
            let suffix = ".xcscheme_^#shared#^_"
            let name: String
            if key.hasSuffix(suffix) {
                name = String(key.dropLast(suffix.count))
            } else if key.hasSuffix(".xcscheme") {
                name = String(key.dropLast(".xcscheme".count))
            } else {
                continue
            }
            guard let entry = value as? [String: Any] else { continue }
            result[name] = State(
                order: (entry["orderHint"] as? NSNumber)?.intValue,
                shown: (entry["isShown"] as? NSNumber)?.boolValue ?? true
            )
        }
        return result
    }
}
