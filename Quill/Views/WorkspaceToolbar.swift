import SwiftUI

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var controller: WorkspaceController

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            WorkspaceRunStopButtons(controller: controller)
        }

        ToolbarItem(placement: .principal) {
            WorkspaceActivityPill(controller: controller)
        }
    }

}

struct WorkspaceRunStopButtons: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button {
            controller.startRun()
        } label: {
            Image(systemName: "play.fill")
        }
        .help("Run")
        .accessibilityIdentifier("toolbar.run")

        Button {
            controller.stop()
        } label: {
            Image(systemName: "stop.fill")
        }
        .help("Stop")
        .disabled(!controller.canStop)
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
                menuLabel(icon: "app", title: controller.selectedScheme ?? "No Scheme", width: 120)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .layoutPriority(1)
            .help("Choose the scheme to build")
            .accessibilityLabel("Scheme")
            .accessibilityIdentifier("toolbar.scheme")

            Menu {
                destinationOptions
            } label: {
                menuLabel(icon: destinationSymbol, title: controller.selectedDestination?.name ?? "No Destination", width: 140)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .layoutPriority(1)
            .help("Choose where to run the app")
            .accessibilityLabel("Destination")
            .accessibilityIdentifier("toolbar.destination")

            Divider()
                .frame(height: 14)
                .layoutMetric("pill.divider")

            HStack(spacing: 6) {

                if controller.isBuilding || controller.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 12, height: 12)
                        .accessibilityIdentifier("toolbar.progress")
                }

                Text(controller.status)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("toolbar.status")
                    .layoutMetric("pill.status")
            }
        }
        .padding(.horizontal, 6)
        .frame(minWidth: 280, maxWidth: 400)
        .layoutMetric("pill")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("toolbar.activity")
    }

    private func menuLabel(icon: String, title: String, width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .imageScale(.small)

            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: width, alignment: .leading)

            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var destinationSymbol: String {
        switch controller.selectedDestination?.kind {
        case .device: "iphone.gen3"
        default: "iphone"
        }
    }

    @ViewBuilder
    private var schemeOptions: some View {
        if controller.schemes.isEmpty {
            Text("No Schemes")
        } else {
            Picker("Scheme", selection: schemeBinding) {
                ForEach(controller.schemes, id: \.self) { scheme in
                    Text(scheme).tag(String?.some(scheme))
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
                ForEach(simulatorGroups, id: \.version) { group in
                    Section("Simulators · iOS \(group.version)") {
                        ForEach(group.items) { destination in
                            Text(destination.name).tag(String?.some(destination.id))
                        }
                    }
                }
                if !deviceDestinations.isEmpty {
                    Section("Devices") {
                        ForEach(deviceDestinations) { destination in
                            Text(destination.name).tag(String?.some(destination.id))
                        }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        Divider()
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
