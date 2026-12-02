import SwiftUI

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var controller: WorkspaceController

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                controller.startRun()
            } label: {
                Image(systemName: "play.fill")
            }
            .help("Run")

            Button {
                controller.stop()
            } label: {
                Image(systemName: "stop.fill")
            }
            .help("Stop")
            .disabled(!controller.isBuilding && !controller.isRunning)

            Button {
                controller.startBuild()
            } label: {
                Image(systemName: "hammer.fill")
            }
            .help("Build")

            Picker("Scheme", selection: schemeBinding) {
                if controller.schemes.isEmpty {
                    Text("No Schemes").tag(String?.none)
                }
                ForEach(controller.schemes, id: \.self) { scheme in
                    Text(scheme).tag(String?.some(scheme))
                }
            }
            .pickerStyle(.menu)
            .help("Choose the scheme to build")
            .accessibilityLabel("Scheme")

            Picker("Destination", selection: destinationBinding) {
                if controller.destinations.isEmpty {
                    Text("No Destinations").tag(String?.none)
                }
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
                Divider()
                Button("Refresh Destinations") {
                    Task { await controller.refreshDestinations() }
                }
            }
            .pickerStyle(.menu)
            .help("Choose where to run the app")
            .accessibilityLabel("Destination")
        }

        ToolbarItem(placement: .principal) {
            HStack(spacing: 6) {
                if controller.isBuilding {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(controller.status)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(minWidth: 120)
        }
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
}
