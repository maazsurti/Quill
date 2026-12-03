import SwiftUI

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var controller: WorkspaceController

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            WorkspaceRunStopButtons(controller: controller)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarItem(placement: .principal) {
            WorkspaceActivityPill(controller: controller)
        }
    }
}

struct WorkspaceRunStopButtons: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        HStack(spacing: 2) {
            toolbarButton(
                symbol: "play.fill",
                help: "Run",
                identifier: "toolbar.run",
                isEnabled: true,
                action: controller.startRun
            )

            toolbarButton(
                symbol: "stop.fill",
                help: "Stop",
                identifier: "toolbar.stop",
                isEnabled: controller.canStop,
                action: controller.stop
            )
        }
    }

    private func toolbarButton(
        symbol: String,
        help: String,
        identifier: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(ToolbarGlyphButtonStyle())
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityIdentifier(identifier)
    }
}

private struct ToolbarGlyphButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foregroundStyle(configuration))
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.primary.opacity(isEnabled ? backgroundOpacity(configuration) : 0))
            )
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovering = $0 }
    }

    private func foregroundStyle(_ configuration: Configuration) -> AnyShapeStyle {
        guard isEnabled else { return AnyShapeStyle(.tertiary) }
        return configuration.isPressed ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
    }

    private func backgroundOpacity(_ configuration: Configuration) -> Double {
        guard isEnabled else { return 0 }
        if configuration.isPressed { return 0.12 }
        return isHovering ? 0.07 : 0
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
                if controller.isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                        .accessibilityIdentifier("toolbar.progress")
                } else {
                    statusDot
                }

                Text(shortStatus)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 60, maxWidth: .infinity, alignment: .trailing)
                    .layoutPriority(2)
                    .help(controller.status)
                    .accessibilityIdentifier("toolbar.status")
                    .layoutMetric("pill.status")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .frame(minWidth: 280, maxWidth: 400)
        .layoutMetric("pill")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("toolbar.activity")
    }

    private var shortStatus: String {
        guard let scheme = controller.selectedScheme, !scheme.isEmpty else { return controller.status }
        return controller.status.replacingOccurrences(of: " " + scheme, with: "")
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.tertiary)
    }

    private var statusDot: some View {
        Circle()
            .fill(statusTone)
            .frame(width: 6, height: 6)
            .accessibilityHidden(true)
    }

    private var statusTone: Color {
        let status = controller.status
        if status.hasPrefix("Build Failed") || status.hasPrefix("Tests Failed") || status.hasPrefix("Stopped") {
            return status.hasPrefix("Stopped") ? .secondary.opacity(0.6) : .red
        }
        if status.hasPrefix("Build Succeeded") || status.hasPrefix("Tests Succeeded") || status.hasPrefix("Running") {
            return .green
        }
        return .secondary.opacity(0.5)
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
