import Foundation
import Observation

@MainActor
@Observable
final class ProjectEditorModel {
    enum Selection: Hashable {
        case project
        case target(String)
    }

    enum Tab: String, CaseIterable, Identifiable {
        case general = "General"
        case signingCapabilities = "Signing & Capabilities"
        case resourceTags = "Resource Tags"
        case info = "Info"
        case buildSettings = "Build Settings"
        case buildPhases = "Build Phases"
        case buildRules = "Build Rules"
        case packageDependencies = "Package Dependencies"

        var id: String { rawValue }
        var title: String { rawValue }

        static func tabs(for selection: Selection) -> [Tab] {
            switch selection {
            case .project:
                [.info, .buildSettings, .packageDependencies]
            case .target:
                [.general, .signingCapabilities, .resourceTags, .info, .buildSettings, .buildPhases, .buildRules]
            }
        }

        static func initialTab(for selection: Selection) -> Tab {
            switch selection {
            case .project: .info
            case .target: .general
            }
        }
    }

    let name: String
    private(set) var data = ProjectEditorData.empty
    private(set) var isLoading = true

    var selection: Selection = .project {
        didSet {
            guard selection != oldValue else { return }
            selectedTab = Tab.initialTab(for: selection)
        }
    }

    var selectedTab: Tab = .info
    var filter = ""

    private let container: XcodeContainer?

    init(container: XcodeContainer?, fallbackName: String) {
        self.container = container
        name = container?.name ?? fallbackName
    }

    var tabs: [Tab] {
        Tab.tabs(for: selection)
    }

    var visibleTargets: [ProjectEditorData.Target] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return data.targets }
        return data.targets.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var selectedTarget: ProjectEditorData.Target? {
        guard case let .target(name) = selection else { return nil }
        return data.targets.first { $0.name == name }
    }

    func select(_ selection: Selection) {
        self.selection = selection
    }

    func select(target: ProjectEditorData.Target) {
        select(.target(target.name))
    }

    func load() async {
        guard isLoading else { return }
        let container = container
        let data = await Task.detached(priority: .userInitiated) {
            ProjectEditorDataLoader.load(container: container)
        }.value
        self.data = data
        isLoading = false
    }
}
