import SwiftUI

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var controller: WorkspaceController
    @Environment(AppModel.self) private var appModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            WorkspaceRunButton(controller: controller)
            WorkspaceStopButton(controller: controller)
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .navigation) {
            WorkspaceSchemeSelector(controller: controller)
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .principal) {
            WorkspaceActivityPill(controller: controller)
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .automatic) {
            Button {
                appModel.requestNewProject()
            } label: {
                Image(systemName: "plus")
            }
            .help("New Project")
            .accessibilityLabel("New Project")
            .accessibilityIdentifier("toolbar.newProject")
        }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: controller.startRun) {
            Image(systemName: controller.canStop ? "arrow.clockwise" : "play.fill")
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .animation(reduceMotion ? nil : .default, value: controller.canStop)
        }
        .help("Run")
        .accessibilityLabel("Run")
        .accessibilityIdentifier("toolbar.run")
    }
}

struct WorkspaceStopButton: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button(action: controller.stop) {
            Image(systemName: "stop.fill")
        }
        .disabled(!controller.canStop)
        .help("Stop")
        .accessibilityLabel("Stop")
        .accessibilityIdentifier("toolbar.stop")
    }
}

struct WorkspaceSchemeSelector: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                schemeOptions
            } label: {
                toolbarSegment(
                    icon: {
                        SchemeToolbarIcon(scheme: controller.selectedScheme, kinds: controller.schemeKinds)
                    },
                    title: controller.selectedScheme ?? "No Scheme"
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("Choose the scheme to build")
            .accessibilityLabel("Scheme")
            .accessibilityIdentifier("toolbar.scheme")

            toolbarChevron()

            Menu {
                destinationOptions
            } label: {
                toolbarSegment(
                    icon: {
                        Image(systemName: toolbarDestinationSymbol(controller.selectedDestination))
                    },
                    title: controller.selectedDestination?.name ?? "No Destination"
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("Choose where to run the app")
            .accessibilityLabel("Destination")
            .accessibilityIdentifier("toolbar.destination")
        }
        .frame(height: 22)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var schemeOptions: some View {
        if controller.schemes.isEmpty {
            Text("No Schemes")
        } else {
            Picker("Scheme", selection: schemeBinding) {
                ForEach(controller.schemes, id: \.self) { scheme in
                    HStack(spacing: 6) {
                        SchemeToolbarIcon(scheme: scheme, kinds: controller.schemeKinds)
                        Text(scheme)
                    }
                    .tag(String?.some(scheme))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    @ViewBuilder
    private var destinationOptions: some View {
        if controller.destinations.isEmpty {
            Text("No Destinations")
        } else {
            Picker("Destination", selection: destinationBinding) {
                if let macOSDestination {
                    Label("My Mac", systemImage: toolbarDestinationSymbol(macOSDestination))
                        .tag(String?.some(macOSDestination.id))
                        .accessibilityIdentifier("destination.mac")
                }
                if !deviceDestinations.isEmpty {
                    Section("Devices") {
                        ForEach(deviceDestinations) { destination in
                            Label(destination.name, systemImage: toolbarDestinationSymbol(destination))
                                .tag(String?.some(destination.id))
                                .accessibilityIdentifier("destination.device")
                        }
                    }
                }
                ForEach(simulatorSections) { section in
                    Section(section.title) {
                        ForEach(section.items) { destination in
                            Label(destination.name, systemImage: toolbarDestinationSymbol(destination))
                                .tag(String?.some(destination.id))
                                .accessibilityIdentifier("destination.simulator")
                        }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("destination.menu")
        }
        Divider()
        Button("Manage Simulators…") {
            WindowActions.shared.simulators?()
        }
        Button("Refresh Destinations") {
            Task { await controller.refreshDestinations() }
        }
    }

    private var schemeBinding: Binding<String?> {
        Binding(
            get: { controller.selectedScheme },
            set: { value in
                guard let value else { return }
                controller.select(scheme: value)
            }
        )
    }

    private var destinationBinding: Binding<String?> {
        Binding(
            get: { controller.selectedDestination?.id },
            set: { value in
                guard let value, let destination = controller.destinations.first(where: { $0.id == value })
                else { return }
                controller.select(destination: destination)
            }
        )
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

    var body: some View {
        Text(controller.status)
            .font(.body)
            .foregroundStyle(statusTone)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 30)
            .help(controller.status)
            .accessibilityIdentifier("toolbar.status")
            .layoutMetric("pill.status")
            .overlay(alignment: .leading) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 5, height: 5)
                    .padding(.leading, 10)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .trailing) {
                HStack(spacing: 6) {
                    if controller.isBusy, !controller.isRunning {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 12, height: 12)
                            .accessibilityIdentifier("toolbar.progress")
                    }
                    issueCounts
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 10)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .frame(maxWidth: 420)
            .animation(reduceMotion || controller.isBusy ? nil : .spring(duration: 0.25), value: controller.status)
            .overlay(alignment: .bottom) {
                if let progress = controller.buildProgressFraction {
                    BuildProgressBar(progress: progress)
                        .padding(.horizontal, BuildProgressBar.cornerInset)
                        .padding(.bottom, 1)
                        .accessibilityHidden(true)
                }
            }
            .layoutMetric("pill")
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("toolbar.activity")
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
        .pointerStyle(.link)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var statusDotColor: Color {
        let status = controller.status
        if status.hasPrefix("Build Failed") || status.hasPrefix("Tests Failed") {
            return .red
        }
        if controller.isRunning || status.hasPrefix("Build Succeeded") || status.hasPrefix("Tests Succeeded") {
            return .green
        }
        if controller.isBusy {
            return .orange
        }
        return .secondary
    }

    private var statusTone: Color {
        let status = controller.status
        if status.hasPrefix("Build Failed") || status.hasPrefix("Tests Failed") {
            return .red
        }
        if status.hasPrefix("Build Succeeded") || status.hasPrefix("Tests Succeeded") {
            return .green
        }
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

private struct SchemeToolbarIcon: View {
    let scheme: String?
    let kinds: [String: SchemeKind]

    var body: some View {
        if let scheme, let kind = kinds[scheme], let image = XcodeIconProvider.image(for: kind) {
            Image(nsImage: image)
                .frame(width: 16, height: 16)
        } else {
            Image(systemName: SchemeKind.symbol(for: scheme ?? "", in: kinds))
                .frame(width: 16, height: 16)
        }
    }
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
