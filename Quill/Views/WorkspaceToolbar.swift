import SwiftUI

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var controller: WorkspaceController

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            WorkspaceRunButton(controller: controller)
            WorkspaceStopButton(controller: controller)
        }

        ToolbarSpacer(.fixed, placement: .navigation)

        ToolbarItemGroup(placement: .navigation) {
            WorkspaceSchemeSelector(controller: controller)
            WorkspaceDestinationSelector(controller: controller)
        }

        ToolbarSpacer(.fixed, placement: .navigation)

        ToolbarItem(placement: .navigation) {
            WorkspaceActivityPill(controller: controller)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

struct WorkspaceRunStopButtons: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        HStack(spacing: 2) {
            WorkspaceRunButton(controller: controller)
            WorkspaceStopButton(controller: controller)
        }
    }
}

struct WorkspaceRunButton: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button {
            controller.startRun()
        } label: {
            Label("Run", systemImage: "play.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(controller.canStop ? Color.secondary : Color.primary)
                .accessibilityLabel("Run")
        }
        .disabled(controller.canStop)
        .frame(width: 26, height: 30)
        .contentShape(Rectangle())
        .help("Run")
        .accessibilityLabel("Run")
        .accessibilityIdentifier("toolbar.run")
    }
}

struct WorkspaceStopButton: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button {
            controller.stop()
        } label: {
            Label("Stop", systemImage: "stop.fill")
                .labelStyle(.iconOnly)
                .foregroundStyle(.primary)
                .accessibilityLabel("Stop")
        }
        .disabled(!controller.canStop)
        .frame(width: 26, height: 30)
        .contentShape(Rectangle())
        .help("Stop")
        .accessibilityLabel("Stop")
        .accessibilityIdentifier("toolbar.stop")
    }
}

struct WorkspaceSchemeSelector: View {
    @Bindable var controller: WorkspaceController
    @State private var schemePickerPresented = false

    var body: some View {
        Button {
            schemePickerPresented = true
        } label: {
            toolbarSegment(
                icon: {
                    if controller.isLoadingSchemes {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        SchemeIcon(
                            scheme: controller.selectedScheme,
                            kinds: controller.schemeKinds,
                            appIcon: controller.selectedScheme.flatMap { controller.schemeAppIcons[$0] }
                        )
                    }
                },
                title: controller.isLoadingSchemes ? "Loading…" : (controller.selectedScheme ?? "No Scheme")
            )
        }
        .popover(isPresented: $schemePickerPresented, arrowEdge: .top) {
            SchemePickerPopover(controller: controller, isPresented: $schemePickerPresented)
        }
        .help("Choose the scheme to build")
        .accessibilityLabel("Scheme")
        .accessibilityIdentifier("toolbar.scheme")
    }
}

struct WorkspaceDestinationSelector: View {
    @Bindable var controller: WorkspaceController
    @State private var destinationPickerPresented = false

    var body: some View {
        Button {
            destinationPickerPresented = true
        } label: {
            toolbarSegment(
                icon: {
                    if controller.isLoadingDestinations {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: toolbarDestinationSymbol(controller.selectedDestination))
                    }
                },
                title: controller.isLoadingDestinations ? "Loading…" : (controller.selectedDestination?.name ?? "No Destination")
            )
        }
        .popover(isPresented: $destinationPickerPresented, arrowEdge: .top) {
            DestinationPickerPopover(controller: controller, isPresented: $destinationPickerPresented)
        }
        .help("Choose where to run the app")
        .accessibilityLabel("Destination")
        .accessibilityIdentifier("toolbar.destination")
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
        if let macOSDestination {
            result.append(item(for: macOSDestination, title: "My Mac"))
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

    private func item(for destination: Destination, title: String, section: String? = nil) -> PickerPopoverItem {
        PickerPopoverItem(
            id: destination.id,
            title: title,
            section: section,
            isSelected: destination.id == controller.selectedDestination?.id,
            icon: AnyView(Image(systemName: toolbarDestinationSymbol(destination))),
            identifier: title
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinAngle: Angle = .degrees(0)

    var body: some View {
        HStack(spacing: 9) {
            statusIndicator
            VStack(alignment: .leading, spacing: 1) {
                Text(projectName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(activity)
                        .font(.system(size: 11))
                        .foregroundStyle(lineTone)
                        .lineLimit(1)
                    if let counts = progressCounts {
                        Text("•")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        Text(counts)
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("toolbar.status")
                .layoutMetric("pill.status")
            }
            Spacer(minLength: 4)
            issueCounts
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .frame(minWidth: 200, idealWidth: 420, maxWidth: 420)
        .glassEffect(.regular, in: .capsule)
        .layoutMetric("pill")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("toolbar.activity")
    }

    @ViewBuilder
    private var statusIndicator: some View {
        if controller.isBuilding {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.4), lineWidth: 3.2)
                if let fraction = controller.buildProgressFraction {
                    Circle()
                        .trim(from: 0, to: min(max(fraction, 0.04), 1))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .linear(duration: 0.15), value: fraction)
                } else {
                    Circle()
                        .trim(from: 0, to: 0.25)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                        .rotationEffect(spinAngle)
                        .onAppear { startSpin() }
                        .onChange(of: controller.buildProgressFraction == nil) { _, indeterminate in
                            if indeterminate { startSpin() } else { spinAngle = .degrees(0) }
                        }
                }
            }
            .frame(width: 22, height: 22)
            .offset(y: -1)
            .accessibilityHidden(true)
        } else if isSucceeded {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .frame(width: 22, height: 22)
                .offset(y: -1)
                .accessibilityHidden(true)
        } else if isFailed {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
                .frame(width: 22, height: 22)
                .offset(y: -1)
                .accessibilityHidden(true)
        } else {
            Color.clear
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        }
    }

    private func startSpin() {
        spinAngle = .degrees(0)
        guard !reduceMotion else { return }
        withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
            spinAngle = .degrees(360)
        }
    }

    private var projectName: String {
        controller.container?.name ?? controller.selectedScheme ?? "Quill"
    }

    private var activity: String {
        if controller.isBuilding { return "Building" }
        if controller.isTesting { return "Testing" }
        if controller.isCleaning { return "Cleaning" }
        if controller.isRunning { return "Running" }
        return controller.status
    }

    private var progressCounts: String? {
        guard controller.isBuilding,
              let planned = controller.buildTasksPlanned,
              planned > 0 else { return nil }
        return "\(controller.buildTasksCompleted)/\(planned)"
    }

    private var isSucceeded: Bool {
        let status = controller.status
        return status.hasPrefix("Build Succeeded")
            || status.hasPrefix("Tests Succeeded")
            || status.hasPrefix("Clean Succeeded")
    }

    private var isFailed: Bool {
        let status = controller.status
        return status.hasPrefix("Build Failed")
            || status.hasPrefix("Tests Failed")
            || status.hasPrefix("Clean Failed")
    }

    private var lineTone: Color {
        controller.isBuilding ? .secondary : statusTone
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
                    identifier: "toolbar.issue.error"
                )
            }
            if controller.warningCount > 0 {
                issueButton(
                    symbol: "exclamationmark.triangle.fill",
                    tint: .yellow,
                    severity: .warning,
                    count: controller.warningCount,
                    label: "\(controller.warningCount) warnings",
                    identifier: "toolbar.issue.warning"
                )
            }
        }
    }

    private func issueButton(symbol: String, tint: Color, severity: Diagnostic.Severity, count: Int, label: String, identifier: String) -> some View {
        Button {
            controller.revealBuildLog()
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
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .pointerStyle(.link)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var statusTone: Color {
        if isFailed { return .red }
        if controller.isRunning || isSucceeded { return .green }
        return .secondary
    }
}

private func toolbarSegment<Icon: View>(@ViewBuilder icon: () -> Icon, title: String) -> some View {
    HStack(spacing: 5) {
        icon()
            .imageScale(.small)
            .foregroundStyle(.secondary)

        Text(title)
            .lineLimit(1)
            .truncationMode(.middle)
            .help(title)

        toolbarChevron()
    }
    .foregroundStyle(.primary)
    .contentShape(Rectangle())
}

private func toolbarChevron() -> some View {
    Image(systemName: "chevron.up.chevron.down")
        .font(.system(size: 7, weight: .semibold))
        .foregroundStyle(.tertiary)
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
