import SwiftUI

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var controller: WorkspaceController

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            WorkspaceRunStopButtons(controller: controller)
        }

        ToolbarItem(placement: .principal) {
            WorkspaceActivityPill(controller: controller)
        }
    }
}

struct WorkspaceRunStopButtons: View {
    @Bindable var controller: WorkspaceController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            Button(action: controller.startRun) {
                Image(systemName: controller.canStop ? "arrow.clockwise" : "play.fill")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .default, value: controller.canStop)
            }
            .help("Run")
            .accessibilityLabel("Run")
            .accessibilityIdentifier("toolbar.run")

            Button(action: controller.stop) {
                Image(systemName: "stop.fill")
            }
            .disabled(!controller.canStop)
            .help("Stop")
            .accessibilityLabel("Stop")
            .accessibilityIdentifier("toolbar.stop")
        }
    }
}

struct WorkspaceActivityPill: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        HStack(spacing: 7) {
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
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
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
        return SchemeKind.symbol(for: scheme)
    }

    private func symbol(for destination: Destination?) -> String {
        guard let name = destination?.name.lowercased() else { return "iphone" }
        if name.contains("ipad") { return "ipad" }
        if name.contains("watch") { return "applewatch" }
        if name.contains("tv") { return "appletv" }
        if name.contains("vision") { return "visionpro" }
        if name.contains("mac") { return "macbook" }
        return "iphone"
    }

    @ViewBuilder
    private var schemeOptions: some View {
        if controller.schemes.isEmpty {
            Text("No Schemes")
        } else {
            Picker("Scheme", selection: schemeBinding) {
                ForEach(controller.schemes, id: \.self) { scheme in
                    Label(scheme, systemImage: SchemeKind.symbol(for: scheme))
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
                if !deviceDestinations.isEmpty {
                    Section("Devices") {
                        ForEach(deviceDestinations) { destination in
                            Label(destination.name, systemImage: symbol(for: destination))
                                .tag(String?.some(destination.id))
                        }
                    }
                }
                ForEach(simulatorGroups, id: \.version) { group in
                    Section("Simulators · iOS \(group.version)") {
                        ForEach(group.items) { destination in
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

    private struct SimulatorGroup {
        let version: String
        let items: [Destination]
    }

    private var simulatorGroups: [SimulatorGroup] {
        var order: [String] = []
        var buckets: [String: [Destination]] = [:]
        for destination in controller.destinations where destination.kind == .simulator {
            if buckets[destination.osVersion] == nil {
                buckets[destination.osVersion] = []
                order.append(destination.osVersion)
            }
            buckets[destination.osVersion]?.append(destination)
        }
        return order
            .sorted { versionKey($0).lexicographicallyPrecedes(versionKey($1)) == false }
            .compactMap { version in
                buckets[version].map { SimulatorGroup(version: version, items: $0) }
            }
    }

    private func versionKey(_ version: String) -> [Int] {
        version.split(separator: ".").compactMap { Int($0) }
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

