import AppKit
import SwiftUI

enum WorkspaceToolbarIdentifier: String, CaseIterable {
    case sidebarToggle = "workspace.sidebarToggle"
    case previewToggle = "workspace.previewToggle"
    case inspectorToggle = "workspace.inspectorToggle"
    case runGroup = "toolbar.runGroup"
    case selectors = "toolbar.selectors"
    case run = "toolbar.run"
    case slice = "toolbar.slice"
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
            HStack(spacing: 8) {
                WorkspaceRunGroup(controller: controller)
                    .layoutPriority(2)
                WorkspaceSliceButton(controller: controller)
                    .layoutPriority(2)
                WorkspaceSelectorGroup(controller: controller)
                    .layoutPriority(1)
            }
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .automatic) {
            WorkspaceActivityPill(controller: controller)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .automatic) {
            PreviewToggleButton(controller: controller)
        }

        ToolbarSpacer(.flexible)

        ToolbarItem(placement: .automatic) {
            InspectorToggleButton(controller: controller)
        }
    }
}

struct PreviewToggleButton: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button {
            controller.togglePreview()
        } label: {
            Label(
                controller.isPreviewVisible ? "Hide Simulator Preview" : "Show Simulator Preview",
                systemImage: "iphone"
            )
            .font(.system(size: 16, weight: .medium))
            .imageScale(.large)
            .foregroundStyle(controller.isPreviewVisible ? Color.accentColor : Color.primary)
        }
        .help(controller.isPreviewVisible ? "Hide Simulator Preview" : "Show Simulator Preview")
        .accessibilityLabel(controller.isPreviewVisible ? "Hide Simulator Preview" : "Show Simulator Preview")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.previewToggle.rawValue)
    }
}

struct InspectorToggleButton: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button {
            controller.toggleInspector()
        } label: {
            Label(
                controller.isInspectorVisible ? "Hide Inspector" : "Show Inspector",
                systemImage: "sidebar.right"
            )
            .font(.system(size: 16, weight: .medium))
            .imageScale(.large)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var runningApps = RunningAppsStore.shared
    @State private var isHovered = false
    @State private var isProcessesPopoverPresented = false
    @State private var collapseTask: Task<Void, Never>?

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var isStopPrimary: Bool {
        controller.canStop || !runningApps.entries.isEmpty
    }

    private var isExpanded: Bool {
        controller.runGroupHoverOverride ?? (!controller.isStatusCompact || isHovered || isProcessesPopoverPresented)
    }

    private var groupWidth: CGFloat {
        (isExpanded ? 80 : 40) + toolbarBarInset * 2
    }

    private var expandedWidth: CGFloat {
        80 + toolbarBarInset * 2
    }

    var body: some View {
        AnimatedRunGroupContainer(
            targetWidth: groupWidth,
            expandedWidth: expandedWidth,
            height: chrome.height(toolbarBarHeight),
            reduceMotion: reduceMotion
        ) {
            HStack(spacing: 0) {
                if controller.isStatusCompact && isStopPrimary {
                    WorkspaceStopButton(controller: controller, processesPresented: $isProcessesPopoverPresented)
                    WorkspaceRunButton(controller: controller)
                        .opacity(isExpanded ? 1 : 0)
                        .allowsHitTesting(isExpanded)
                } else {
                    WorkspaceRunButton(controller: controller)
                    WorkspaceStopButton(controller: controller, processesPresented: $isProcessesPopoverPresented)
                        .opacity(isExpanded ? 1 : 0)
                        .allowsHitTesting(isExpanded)
                }
            }
            .padding(.horizontal, toolbarBarInset)
            .frame(width: expandedWidth, height: chrome.height(toolbarBarHeight), alignment: .leading)
        }
        .glassEffect(.regular, in: .capsule)
        .onHover { hovering in
            if hovering {
                collapseTask?.cancel()
                collapseTask = nil
                isHovered = true
            } else {
                collapseTask?.cancel()
                collapseTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled else { return }
                    isHovered = false
                }
            }
        }
        .onDisappear {
            collapseTask?.cancel()
            collapseTask = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.runGroup.rawValue)
    }
}

private struct AnimatedRunGroupContainer<Content: View>: NSViewRepresentable {
    let targetWidth: CGFloat
    let expandedWidth: CGFloat
    let height: CGFloat
    let reduceMotion: Bool
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> RunGroupContainerView<Content> {
        RunGroupContainerView(
            targetWidth: targetWidth,
            expandedWidth: expandedWidth,
            height: height,
            rootView: content()
        )
    }

    func updateNSView(_ view: RunGroupContainerView<Content>, context: Context) {
        view.update(
            targetWidth: targetWidth,
            expandedWidth: expandedWidth,
            height: height,
            reduceMotion: reduceMotion,
            rootView: content()
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RunGroupContainerView<Content>, context: Context) -> CGSize? {
        CGSize(width: targetWidth, height: height)
    }
}

private final class RunGroupContainerView<Content: View>: NSView {
    private let hostingView: NSHostingView<Content>
    private var widthConstraint: NSLayoutConstraint!
    private var heightConstraint: NSLayoutConstraint!
    private var hostingWidthConstraint: NSLayoutConstraint!
    private var currentTargetWidth: CGFloat
    private var currentHeight: CGFloat

    init(targetWidth: CGFloat, expandedWidth: CGFloat, height: CGFloat, rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        self.currentTargetWidth = targetWidth
        self.currentHeight = height
        super.init(frame: NSRect(x: 0, y: 0, width: targetWidth, height: height))

        wantsLayer = true
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false

        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)

        widthConstraint = widthAnchor.constraint(equalToConstant: targetWidth)
        heightConstraint = heightAnchor.constraint(equalToConstant: height)
        hostingWidthConstraint = hostingView.widthAnchor.constraint(equalToConstant: expandedWidth)

        NSLayoutConstraint.activate([
            widthConstraint,
            heightConstraint,
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor),
            hostingWidthConstraint
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: currentTargetWidth, height: currentHeight)
    }

    func update(
        targetWidth: CGFloat,
        expandedWidth: CGFloat,
        height: CGFloat,
        reduceMotion: Bool,
        rootView: Content
    ) {
        hostingView.rootView = rootView
        hostingWidthConstraint.constant = expandedWidth
        heightConstraint.constant = height
        currentHeight = height

        let widthChanged = abs(currentTargetWidth - targetWidth) > 0.5
        currentTargetWidth = targetWidth
        guard widthChanged else { return }

        if reduceMotion || window == nil {
            widthConstraint.constant = targetWidth
            invalidateIntrinsicContentSize()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.allowsImplicitAnimation = true
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            widthConstraint.animator().constant = targetWidth
            invalidateIntrinsicContentSize()
            superview?.layoutSubtreeIfNeeded()
        }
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

struct WorkspaceSliceButton: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        Button {
            controller.sliceActiveFile()
        } label: {
            Image(systemName: "bolt.fill")
                .font(chrome.font(15, weight: .medium))
                .frame(width: chrome.height(toolbarBarHeight), height: chrome.height(toolbarBarHeight))
        }
        .buttonStyle(ToolbarControlStyle())
        .glassEffect(.regular.interactive(), in: .circle)
        .disabled(controller.activeDocument?.url.pathExtension.lowercased() != "swift")
        .help("Hot-load active UIKit file into Simulator")
        .accessibilityLabel("Slice Active File")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.slice.rawValue)
    }
}

struct WorkspaceStopButton: View {
    @Bindable var controller: WorkspaceController
    @Binding var processesPresented: Bool
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @State private var runningApps = RunningAppsStore.shared
    @State private var isHolding = false
    @State private var didLongPress = false
    @State private var holdTask: Task<Void, Never>?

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
        .buttonStyle(ToolbarControlStyle(onPressingChanged: handlePressingChanged))
        .disabled(!canStop)
        .help("Stop; hold to see running processes")
        .accessibilityLabel("Stop")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.stop.rawValue)
        .onDisappear {
            cancelHold()
        }
        .onChange(of: runningApps.entries.isEmpty) { _, isEmpty in
            if isEmpty {
                processesPresented = false
            }
        }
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

    private func handlePressingChanged(_ isPressed: Bool) {
        if isPressed {
            startHold()
        } else {
            cancelHold()
        }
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
        guard !isHolding, !runningApps.entries.isEmpty else { return }
        isHolding = true
        didLongPress = false
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, isHolding, !runningApps.entries.isEmpty else { return }
            didLongPress = true
            isHolding = false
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
    @State private var statusPopoverPresented = false

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isCompact: Bool {
        controller.isStatusCompact
    }

    private var compactAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .spring(duration: 0.2, bounce: 0.0)
    }

    var body: some View {
        AnimatedActivityPillContainer(
            minWidth: isCompact ? 0 : 140,
            maxWidth: isCompact ? 200 : 420,
            height: chrome.height(toolbarBarHeight),
            reduceMotion: reduceMotion,
            content: Group {
                if isCompact {
                    compactPill
                } else {
                    fullPill
                }
            }
            .animation(compactAnimation, value: isCompact)
        )
        .glassEffect(.regular, in: .capsule)
        .layoutMetric("pill")
        .accessibilityElement(children: isCompact ? .combine : .contain)
        .accessibilityLabel(isCompact ? compactAccessibilityLabel : "")
        .accessibilityIdentifier(WorkspaceToolbarIdentifier.activity.rawValue)
        .help(statusTooltip)
        .popover(isPresented: $statusPopoverPresented, arrowEdge: .bottom) {
            statusPopover
        }
    }

    private var compactPill: some View {
        Button {
            statusPopoverPresented.toggle()
        } label: {
            HStack(spacing: 5) {
                statusIndicator
                compactIssueBadges
            }
            .padding(.horizontal, 10)
            .frame(height: chrome.height(toolbarBarHeight))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var statusPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsProjectName {
                Text(projectName)
                    .font(chrome.font(13, weight: .semibold))
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                statusIndicator
                HStack(spacing: 5) {
                    statusText
                    if let counts = progressCounts {
                        Text(counts)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .font(chrome.font(12))
            }
            if controller.errorCount > 0 || controller.warningCount > 0 {
                Divider()
                issueCounts
            }
        }
        .padding(12)
        .frame(minWidth: 220, maxWidth: 320, alignment: .leading)
    }

    @ViewBuilder
    private var compactIssueBadges: some View {
        if controller.errorCount > 0 {
            HStack(spacing: 2) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                Text("\(controller.errorCount)")
                    .font(chrome.font(11, weight: .medium))
                    .monospacedDigit()
            }
        }
        if controller.warningCount > 0 {
            HStack(spacing: 2) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.yellow)
                Text("\(controller.warningCount)")
                    .font(chrome.font(11, weight: .medium))
                    .monospacedDigit()
            }
        }
    }

    private var compactAccessibilityLabel: String {
        var parts = [statusTooltip]
        if controller.errorCount > 0 {
            parts.append("\(controller.errorCount) errors")
        }
        if controller.warningCount > 0 {
            parts.append("\(controller.warningCount) warnings")
        }
        return parts.joined(separator: ", ")
    }

    private var statusTooltip: String {
        controller.displayedActivityState == .running
            ? (controller.runningAppSummary ?? controller.status)
            : (controller.activityState == .loadingProject ? "Loading…" : controller.status)
    }

    private var fullPill: some View {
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
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .font(chrome.font(12))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(WorkspaceToolbarIdentifier.status.rawValue)
            .layoutMetric("pill.status")
            Spacer(minLength: 6)
            issueCounts
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.leading, 11)
        .padding(.trailing, 14)
        .frame(height: chrome.height(toolbarBarHeight))
        .frame(minWidth: 140, maxWidth: 420)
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

private struct AnimatedActivityPillContainer<Content: View>: NSViewRepresentable {
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let height: CGFloat
    let reduceMotion: Bool
    let content: Content

    func makeNSView(context: Context) -> ActivityPillContainerView<Content> {
        ActivityPillContainerView(
            minWidth: minWidth,
            maxWidth: maxWidth,
            height: height,
            rootView: content
        )
    }

    func updateNSView(_ view: ActivityPillContainerView<Content>, context: Context) {
        view.update(
            minWidth: minWidth,
            maxWidth: maxWidth,
            height: height,
            reduceMotion: reduceMotion,
            rootView: content
        )
    }
}

private struct FixedWidthPillContent<Content: View>: View {
    let content: Content

    var body: some View {
        content.fixedSize(horizontal: true, vertical: false)
    }
}

private final class ActivityPillContainerView<Content: View>: NSView {
    private let hostingView: NSHostingView<Content>
    private let sizingController: NSHostingController<FixedWidthPillContent<Content>>
    private var widthConstraint: NSLayoutConstraint!
    private var heightConstraint: NSLayoutConstraint!
    private var currentTargetWidth: CGFloat
    private var currentHeight: CGFloat

    init(minWidth: CGFloat, maxWidth: CGFloat, height: CGFloat, rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        self.hostingView.sizingOptions = []
        self.sizingController = NSHostingController(rootView: FixedWidthPillContent(content: rootView))
        self.sizingController.sizingOptions = []
        let initialWidth = Self.clampedWidth(
            using: sizingController,
            rootView: rootView,
            minWidth: minWidth,
            maxWidth: maxWidth,
            height: height
        )
        self.currentTargetWidth = initialWidth
        self.currentHeight = height
        super.init(frame: NSRect(x: 0, y: 0, width: initialWidth, height: height))

        wantsLayer = true
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false

        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)

        widthConstraint = widthAnchor.constraint(equalToConstant: initialWidth)
        heightConstraint = heightAnchor.constraint(equalToConstant: height)

        NSLayoutConstraint.activate([
            widthConstraint,
            heightConstraint,
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: currentTargetWidth, height: currentHeight)
    }

    func update(
        minWidth: CGFloat,
        maxWidth: CGFloat,
        height: CGFloat,
        reduceMotion: Bool,
        rootView: Content
    ) {
        hostingView.rootView = rootView
        heightConstraint.constant = height
        currentHeight = height

        let targetWidth = Self.clampedWidth(
            using: sizingController,
            rootView: rootView,
            minWidth: minWidth,
            maxWidth: maxWidth,
            height: height
        )
        let widthChanged = abs(currentTargetWidth - targetWidth) > 0.5
        currentTargetWidth = targetWidth
        guard widthChanged else { return }

        if reduceMotion || window == nil {
            widthConstraint.constant = targetWidth
            invalidateIntrinsicContentSize()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.allowsImplicitAnimation = true
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            widthConstraint.animator().constant = targetWidth
            invalidateIntrinsicContentSize()
            superview?.layoutSubtreeIfNeeded()
        }
    }

    private static func clampedWidth(
        using sizingController: NSHostingController<FixedWidthPillContent<Content>>,
        rootView: Content,
        minWidth: CGFloat,
        maxWidth: CGFloat,
        height: CGFloat
    ) -> CGFloat {
        sizingController.rootView = FixedWidthPillContent(content: rootView)
        let measured = ceil(sizingController.sizeThatFits(in: CGSize(width: maxWidth, height: height)).width)
        return min(max(measured, minWidth), maxWidth)
    }
}

struct ToolbarControlStyle: ButtonStyle {
    var onPressingChanged: ((Bool) -> Void)? = nil

    func makeBody(configuration: Configuration) -> some View {
        ToolbarControlBody(
            configuration: configuration,
            onPressingChanged: onPressingChanged
        )
    }
}

private struct ToolbarControlBody: View {
    let configuration: ButtonStyleConfiguration
    let onPressingChanged: ((Bool) -> Void)?
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .foregroundStyle(.primary)
            .opacity(isEnabled ? 1 : 0.35)
            .background(Capsule().fill(Color.primary.opacity(highlight)))
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
            .onChange(of: configuration.isPressed) { _, isPressed in
                onPressingChanged?(isPressed)
            }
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
