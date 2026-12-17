import AppKit
import SwiftUI

enum WorkspaceToolbarIdentifier: String, CaseIterable {
    case sidebarToggle = "workspace.sidebarToggle"
    case inspectorToggle = "workspace.inspectorToggle"
    case runGroup = "toolbar.runGroup"
    case selectors = "toolbar.selectors"
    case run = "toolbar.run"
    case stop = "toolbar.stop"
    case scheme = "toolbar.scheme"
    case destination = "toolbar.destination"
    case status = "toolbar.status"
    case activity = "toolbar.activity"
    case processes = "toolbar.processes"
    case processRow = "toolbar.process.row"
    case issueError = "toolbar.issue.error"
    case issueWarning = "toolbar.issue.warning"
}

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var controller: WorkspaceController

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            SidebarToggleButton(controller: controller)
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .navigation) {
            WorkspaceRunGroup(controller: controller)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarItem(placement: .navigation) {
            WorkspaceSelectorGroup(controller: controller)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarItem(placement: .navigation) {
            WorkspaceActivityPill(controller: controller)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.flexible)

        ToolbarItem(placement: .automatic) {
            InspectorToggleButton(controller: controller)
        }
    }
}

struct SidebarToggleButton: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button {
            controller.toggleNavigator()
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 15, weight: .medium))
        }
        .help(controller.isNavigatorVisible ? "Hide Sidebar" : "Show Sidebar")
        .accessibilityLabel(controller.isNavigatorVisible ? "Hide Sidebar" : "Show Sidebar")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.sidebarToggle.rawValue)
    }
}

struct InspectorToggleButton: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button {
            controller.toggleInspector()
        } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 15, weight: .medium))
        }
        .help(controller.isInspectorVisible ? "Hide Inspector" : "Show Inspector")
        .accessibilityLabel(controller.isInspectorVisible ? "Hide Inspector" : "Show Inspector")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.inspectorToggle.rawValue)
    }
}

private let toolbarBarHeight: CGFloat = 34
private let toolbarBarInset: CGFloat = 3
private let toolbarControlHeight: CGFloat = toolbarBarHeight - toolbarBarInset * 2

struct WorkspaceRunGroup: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        HStack(spacing: 0) {
            WorkspaceRunButton(controller: controller)
            WorkspaceStopButton(controller: controller)
        }
        .padding(.horizontal, toolbarBarInset)
        .frame(height: chrome.height(toolbarBarHeight))
        .glassEffect(.regular, in: .capsule)
        .padding(.trailing, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.runGroup.rawValue)
    }
}

struct WorkspaceSelectorGroup: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        HStack(spacing: 0) {
            WorkspaceSchemeSelector(controller: controller)
            WorkspaceDestinationSelector(controller: controller)
        }
        .padding(.horizontal, toolbarBarInset)
        .frame(height: chrome.height(toolbarBarHeight))
        .glassEffect(.regular, in: .capsule)
        .padding(.trailing, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.selectors.rawValue)
    }
}

struct WorkspaceRunButton: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        Button {
            controller.startRun()
        } label: {
            Image(systemName: "play.fill")
                .font(chrome.font(15, weight: .medium))
                .frame(width: 40, height: chrome.height(toolbarControlHeight))
        }
        .buttonStyle(ToolbarControlStyle())
        .help(controller.isRunQueued ? "Run queued" : "Run")
        .accessibilityLabel(controller.isRunQueued ? "Run queued" : "Run")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.run.rawValue)
    }
}

struct WorkspaceStopButton: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @State private var runningApps = RunningAppsStore.shared
    @State private var isHolding = false
    @State private var didLongPress = false
    @State private var holdTask: Task<Void, Never>?
    @State private var processesPresented = false

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var canStop: Bool {
        controller.canStop || !runningApps.entries.isEmpty
    }

    var body: some View {
        Button {
            press()
        } label: {
            Image(systemName: "stop.fill")
                .font(chrome.font(14, weight: .medium))
                .frame(width: 40, height: chrome.height(toolbarControlHeight))
        }
        .buttonStyle(ToolbarControlStyle())
        .disabled(!canStop)
        .help("Stop; hold to see running processes")
        .accessibilityLabel("Stop")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.stop.rawValue)
        .simultaneousGesture(holdGesture)
        .popover(isPresented: $processesPresented, arrowEdge: .bottom) {
            RunningProcessesPopover(
                items: runningApps.entries.map(RunningProcessItem.init),
                onClose: { item in
                    guard let entry = runningApps.entries.first(where: { $0.id == item.id }) else { return }
                    RunningAppsStore.shared.stop(entry)
                    if runningApps.entries.isEmpty { processesPresented = false }
                }
            )
        }
    }

    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in startHold() }
            .onEnded { _ in cancelHold() }
    }

    private func press() {
        if didLongPress {
            didLongPress = false
            return
        }
        if controller.canStop {
            controller.stop()
        } else if !runningApps.entries.isEmpty {
            processesPresented = true
        }
    }

    private func startHold() {
        guard !isHolding else { return }
        isHolding = true
        didLongPress = false
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, isHolding else { return }
            didLongPress = true
            processesPresented = true
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        isHolding = false
    }
}
struct WorkspaceSchemeSelector: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @State private var schemePickerPresented = false

    var body: some View {
        Button {
            schemePickerPresented = true
        } label: {
            toolbarSegment(
                chrome: chrome,
                icon: {
                    if controller.isLoadingSchemes {
                        ToolbarSpinner(size: 12)
                    } else {
                        SchemeIcon(
                            scheme: controller.selectedScheme,
                            kinds: controller.schemeKinds,
                            appIcon: controller.selectedScheme.flatMap { controller.schemeAppIcons[$0] },
                            size: chrome.scaled(16)
                        )
                    }
                },
                title: controller.isLoadingSchemes ? "Loading…" : (controller.selectedScheme ?? "No Scheme")
            )
        }
        .buttonStyle(ToolbarControlStyle())
        .popover(isPresented: $schemePickerPresented, arrowEdge: .bottom) {
            SchemePickerPopover(controller: controller, isPresented: $schemePickerPresented)
        }
        .help("Choose the scheme to build")
        .accessibilityLabel("Scheme")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.scheme.rawValue)
    }
}

struct WorkspaceDestinationSelector: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @State private var destinationPickerPresented = false

    var body: some View {
        Button {
            destinationPickerPresented = true
        } label: {
            toolbarSegment(
                chrome: chrome,
                icon: {
                    if controller.isLoadingDestinations {
                        ToolbarSpinner(size: 12)
                    } else {
                        Image(systemName: toolbarDestinationSymbol(controller.selectedDestination))
                            .font(chrome.font(13))
                            .foregroundStyle(.secondary)
                    }
                },
                title: controller.isLoadingDestinations ? "Loading…" : (controller.selectedDestination?.name ?? "No Destination")
            )
        }
        .buttonStyle(ToolbarControlStyle())
        .popover(isPresented: $destinationPickerPresented, arrowEdge: .bottom) {
            DestinationPickerPopover(controller: controller, isPresented: $destinationPickerPresented)
        }
        .help("Choose where to run the app")
        .accessibilityLabel("Destination")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.destination.rawValue)
    }
}

struct DestinationPickerPopover: View {
    @Bindable var controller: WorkspaceController
    @Binding var isPresented: Bool

    var body: some View {
        PickerPopover(
            items: items,
            actions: actions,
            initialSelection: controller.selectedDestination?.id,
            emptyMessage: emptyMessage,
            isPresented: $isPresented
        )
    }

    private var emptyMessage: String {
        controller.destinations.isEmpty ? "No Destinations" : "No Matches"
    }

    private var items: [PickerPopoverItem] {
        var result: [PickerPopoverItem] = []
        let recents = RecentSelections.available(.destinations, in: controller.destinations.map(\.id))
        for id in recents {
            if let destination = controller.destinations.first(where: { $0.id == id }) {
                result.append(item(for: destination, title: title(for: destination), section: "Recent", isRecent: true))
            }
        }
        if let macOSDestination {
            result.append(item(for: macOSDestination, title: "My Mac", section: recents.isEmpty ? nil : "This Mac"))
        }
        for destination in deviceDestinations {
            result.append(item(for: destination, title: destination.name, section: "Devices"))
        }
        for section in simulatorSections {
            for destination in section.items {
                result.append(item(for: destination, title: destination.name, section: section.title))
            }
        }
        return result
    }

    private func title(for destination: Destination) -> String {
        if destination.platform == .macOS { return "My Mac" }
        guard destination.kind == .simulator, !destination.osVersion.isEmpty else { return destination.name }
        return "\(destination.name) · \(destination.osVersion)"
    }

    private func item(
        for destination: Destination,
        title: String,
        section: String? = nil,
        isRecent: Bool = false
    ) -> PickerPopoverItem {
        PickerPopoverItem(
            id: isRecent ? "recent:\(destination.id)" : destination.id,
            title: title,
            section: section,
            isSelected: !isRecent && destination.id == controller.selectedDestination?.id,
            isRecent: isRecent,
            icon: AnyView(Image(systemName: toolbarDestinationSymbol(destination))),
            identifier: isRecent ? "recent.\(title)" : title
        ) {
            choose(destination)
        }
    }

    private var actions: [PickerPopoverItem] {
        [
            PickerPopoverItem(id: "action.Manage Simulators…", title: "Manage Simulators…", isAction: true) {
                WindowActions.shared.simulators?()
            },
            PickerPopoverItem(id: "action.Refresh Destinations", title: "Refresh Destinations", isAction: true) {
                Task { await controller.refreshDestinations() }
            }
        ]
    }

    private func choose(_ destination: Destination) {
        controller.select(destination: destination)
        RecentSelections.record(destination.id, as: .destinations)
        isPresented = false
    }

    private struct SimulatorSection: Identifiable {
        let platform: Destination.Platform
        let version: String
        let items: [Destination]

        var id: String { "\(platform.rawValue) \(version)" }

        var title: String {
            "Simulators · \(platform.rawValue) \(version)"
        }
    }

    private var simulatorSections: [SimulatorSection] {
        var result: [SimulatorSection] = []
        for platform in Destination.Platform.allCases where platform != .macOS {
            var buckets: [String: [Destination]] = [:]
            for destination in controller.destinations
            where destination.kind == .simulator && destination.platform == platform {
                buckets[destination.osVersion, default: []].append(destination)
            }
            let versions = buckets.keys.sorted { lhs, rhs in
                versionKey(lhs).lexicographicallyPrecedes(versionKey(rhs)) == false
            }
            for version in versions {
                guard let items = buckets[version] else { continue }
                result.append(SimulatorSection(platform: platform, version: version, items: items))
            }
        }
        return result
    }

    private func versionKey(_ version: String) -> [Int] {
        version.split(separator: ".").compactMap { Int($0) }
    }

    private var macOSDestination: Destination? {
        controller.destinations.first { $0.kind == .macOS }
    }

    private var deviceDestinations: [Destination] {
        controller.destinations.filter { $0.kind == .device }
    }
}

struct WorkspaceActivityPill: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            statusIndicator
            if showsProjectName {
                Text(projectName)
                    .font(chrome.font(13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
            }
            HStack(spacing: 5) {
                statusText
                if let counts = progressCounts {
                    Text(counts)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
            .font(chrome.font(12))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(WorkspaceToolbarIdentifier.status.rawValue)
            .layoutMetric("pill.status")
            Spacer(minLength: 6)
            issueCounts
        }
        .padding(.leading, 11)
        .padding(.trailing, 14)
        .frame(height: chrome.height(toolbarBarHeight))
        .frame(minWidth: 280, idealWidth: 280, maxWidth: 420)
        .glassEffect(.regular, in: .capsule)
        .layoutMetric("pill")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.activity.rawValue)
        .help(controller.displayedActivityState == .running
              ? (controller.runningAppSummary ?? controller.status)
              : (controller.activityState == .loadingProject ? "Loading…" : controller.status))
    }

    private var statusText: some View {
        Text(activity)
            .foregroundStyle(lineTone)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(height: chrome.scaled(statusLineHeight), alignment: .leading)
    }

    private var statusIndicator: some View {
        ZStack {
            indicatorContent
                .id(controller.displayedActivityState)
                .transition(indicatorTransition)
        }
        .frame(width: 16, height: 16)
        .animation(reduceMotion ? .easeInOut(duration: 0.12) : .spring(duration: 0.15, bounce: 0.2), value: controller.displayedActivityState)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var indicatorContent: some View {
        switch controller.displayedActivityState {
        case .loadingProject, .building, .testing, .cleaning, .packageAction, .loadingPackages:
            ToolbarSpinner(size: 14)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 14))
                .foregroundStyle(.red)
        case .running:
            Circle()
                .fill(.green)
                .frame(width: 8, height: 8)
        case .idle, .stopped:
            Image(systemName: "hammer.fill")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
        }
    }

    private var indicatorTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.6))
    }

    private var projectName: String {
        controller.container?.name ?? controller.selectedScheme ?? "Quill"
    }

    private var showsProjectName: Bool {
        guard let scheme = controller.selectedScheme else { return true }
        return projectName != scheme
    }

    private var activity: String {
        switch controller.displayedActivityState {
        case .loadingProject:
            return "Loading…"
        case .running:
            return "Running"
        case .loadingPackages:
            return "Loading packages\u{2026}"
        case .idle, .building, .testing, .cleaning, .packageAction, .succeeded, .failed, .stopped:
            return controller.status
        }
    }

    private var progressCounts: String? {
        guard controller.isBuilding,
              let planned = controller.buildTasksPlanned,
              planned > 0 else { return nil }
        return "\(controller.buildTasksCompleted)/\(planned)"
    }

    private var lineTone: Color {
        switch controller.displayedActivityState {
        case .failed:
            return .red
        case .running, .succeeded:
            return .green
        case .idle, .loadingProject, .building, .testing, .cleaning, .packageAction, .loadingPackages, .stopped:
            return .secondary
        }
    }

    @ViewBuilder
    private var issueCounts: some View {
        HStack(spacing: 6) {
            if controller.errorCount > 0 {
                issueButton(
                    symbol: "xmark.octagon.fill",
                    tint: .red,
                    severity: .error,
                    count: controller.errorCount,
                    label: "\(controller.errorCount) errors",
                    identifier: .issueError
                )
            }
            if controller.warningCount > 0 {
                issueButton(
                    symbol: "exclamationmark.triangle.fill",
                    tint: .yellow,
                    severity: .warning,
                    count: controller.warningCount,
                    label: "\(controller.warningCount) warnings",
                    identifier: .issueWarning
                )
            }
        }
    }

    private func issueButton(symbol: String, tint: Color, severity: Diagnostic.Severity, count: Int, label: String, identifier: WorkspaceToolbarIdentifier) -> some View {
        Button {
            controller.revealIssues()
            if let issue = controller.diagnostics.first(where: { $0.severity == severity }),
               let url = issue.fileURL {
                controller.openDocument(at: url, line: issue.line, column: issue.column)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .pointerStyle(.link)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier.rawValue)
    }
}

private let statusLineHeight = ceil(NSFont.systemFont(ofSize: 12).ascender - NSFont.systemFont(ofSize: 12).descender + NSFont.systemFont(ofSize: 12).leading)

struct ToolbarControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToolbarControlBody(configuration: configuration)
    }
}

private struct ToolbarControlBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .foregroundStyle(.primary)
            .opacity(isEnabled ? 1 : 0.35)
            .background(Capsule().fill(Color.primary.opacity(highlight)))
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var highlight: Double {
        guard isEnabled else { return 0 }
        if configuration.isPressed { return 0.14 }
        return isHovered ? 0.07 : 0
    }
}

struct ToolbarSpinner: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SpinnerLayerView(size: size, reduceMotion: reduceMotion)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private func toolbarSegment<Icon: View>(chrome: ChromeText, @ViewBuilder icon: () -> Icon, title: String) -> some View {
    HStack(spacing: 6) {
        icon()
            .frame(width: chrome.scaled(16), height: chrome.scaled(16))

        Text(title)
            .font(chrome.font(13))
            .lineLimit(1)
            .truncationMode(.middle)
            .help(title)

        Image(systemName: "chevron.up.chevron.down")
            .font(chrome.font(8, weight: .semibold))
            .foregroundStyle(.tertiary)
    }
    .padding(.leading, 9)
    .padding(.trailing, 10)
    .frame(height: chrome.height(toolbarControlHeight))
}
private func toolbarDestinationSymbol(_ destination: Destination?) -> String {
    guard let destination else { return "iphone" }
    switch destination.platform {
    case .macOS: return "desktopcomputer"
    case .watchOS: return "applewatch"
    case .tvOS: return "appletv"
    case .visionOS: return "visionpro"
    case .iOS:
        return destination.name.lowercased().contains("ipad") ? "ipad" : "iphone"
    }
}
