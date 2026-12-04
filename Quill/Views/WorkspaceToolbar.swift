import SwiftUI

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var controller: WorkspaceController

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            WorkspaceRunButton(controller: controller)
            WorkspaceStopButton(controller: controller)
        }

        ToolbarItem(placement: .principal) {
            WorkspaceActivityPill(controller: controller)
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

struct WorkspaceActivityPill: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                schemeOptions
            } label: {
                segment(icon: schemeSymbol, title: controller.selectedScheme ?? "No Scheme", width: 130)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .layoutPriority(1)
            .help("Choose the scheme to build")
            .accessibilityLabel("Scheme")
            .accessibilityIdentifier("toolbar.scheme")

            chevron

            Menu {
                destinationOptions
            } label: {
                segment(icon: symbol(for: controller.selectedDestination), title: controller.selectedDestination?.name ?? "No Destination", width: 150)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .layoutPriority(1)
            .help("Choose where to run the app")
            .accessibilityLabel("Destination")
            .accessibilityIdentifier("toolbar.destination")

            Divider()
                .frame(height: 12)
                .layoutMetric("pill.divider")

            HStack(spacing: 6) {
                if controller.isBusy, !controller.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                        .accessibilityIdentifier("toolbar.progress")
                }

                Text(controller.status)
                    .font(.callout)
                    .foregroundStyle(statusTone)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(2)
                    .help(controller.status)
                    .accessibilityIdentifier("toolbar.status")
                    .layoutMetric("pill.status")

                issueCounts
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(3)
            }
        }
        .frame(height: 22)
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .frame(minWidth: 280, maxWidth: 400)
        .overlay(alignment: .bottom) {
            BuildProgressBar(progress: controller.buildProgress)
                .padding(.horizontal, BuildProgressBar.cornerInset)
                .padding(.bottom, 1)
                .opacity(controller.showsBuildProgress ? 1 : 0)
                .animation(.linear(duration: 0.3), value: controller.showsBuildProgress)
                .accessibilityHidden(true)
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
                    count: controller.errorCount,
                    label: "\(controller.errorCount) errors"
                )
            }
            if controller.warningCount > 0 {
                issueButton(
                    symbol: "exclamationmark.triangle.fill",
                    tint: .yellow,
                    count: controller.warningCount,
                    label: "\(controller.warningCount) warnings"
                )
            }
        }
    }

    private func issueButton(symbol: String, tint: Color, count: Int, label: String) -> some View {
        Button {
            controller.select(sidebar: .issues)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.tertiary)
    }

    private var statusTone: Color {
        let status = controller.status
        if status.hasPrefix("Build Failed") || status.hasPrefix("Tests Failed") {
            return .red
        }
        return .secondary
    }

    private func segment(icon: String, title: String, width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .imageScale(.small)
                .foregroundStyle(.secondary)

            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: width, alignment: .leading)
                .help(title)

            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
    }

    private var schemeSymbol: String {
        guard let scheme = controller.selectedScheme else { return "hammer" }
        return SchemeKind.symbol(for: scheme, in: controller.schemeKinds)
    }

    private func symbol(for destination: Destination?) -> String {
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

    @ViewBuilder
    private var schemeOptions: some View {
        if controller.schemes.isEmpty {
            Text("No Schemes")
        } else {
            Picker("Scheme", selection: schemeBinding) {
                ForEach(controller.schemes, id: \.self) { scheme in
                    Label(scheme, systemImage: SchemeKind.symbol(for: scheme, in: controller.schemeKinds))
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
                    Label("My Mac", systemImage: symbol(for: macOSDestination))
                        .tag(String?.some(macOSDestination.id))
                }
                if !deviceDestinations.isEmpty {
                    Section("Devices") {
                        ForEach(deviceDestinations) { destination in
                            Label(destination.name, systemImage: symbol(for: destination))
                                .tag(String?.some(destination.id))
                        }
                    }
                }
                ForEach(simulatorSections) { section in
                    Section(section.title) {
                        ForEach(section.items) { destination in
                            Label(destination.name, systemImage: symbol(for: destination))
                                .tag(String?.some(destination.id))
                        }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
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

struct BuildProgressBar: View {
    let progress: BuildProgress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var slide: CGFloat = -0.3

    static let cornerInset: CGFloat = 11

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.accentColor.opacity(0.15))
                switch progress {
                case let .determinate(fraction):
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(0, min(1, fraction)) * width)
                        .animation(.linear(duration: 0.15), value: fraction)
                case .indeterminate:
                    if reduceMotion {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: width * 0.3)
                    } else {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: width * 0.3)
                            .offset(x: slide * width)
                            .onAppear { startSliding() }
                            .onChange(of: width) {
                                startSliding()
                            }
                    }
                case .idle:
                    EmptyView()
                }
            }
        }
        .frame(height: 2)
    }

    private func startSliding() {
        slide = -0.3
        withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
            slide = 1
        }
    }
}

