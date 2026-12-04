import AppKit
import SwiftUI

struct SimulatorsView: View {
    @State private var model = SimulatorListModel()
    @State private var isNewPresented = false
    @State private var isRenamePresented = false
    @State private var renameTarget: Simulator?
    @State private var eraseTarget: Simulator?
    @State private var deleteTarget: Simulator?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            detail
        }
        .frame(minWidth: 760, minHeight: 440)
        .background(WindowSizer(size: NSSize(width: 900, height: 560), minimumSize: NSSize(width: 760, height: 440)))
        .task {
            guard model.isLoaded == false else { return }
            await model.load()
        }
        .sheet(isPresented: $isNewPresented) {
            NewSimulatorSheet(catalog: model.catalog) { name, deviceType, runtime in
                try await model.create(name: name, deviceType: deviceType, runtime: runtime)
            }
        }
        .sheet(isPresented: $isRenamePresented) {
            if let target = renameTarget {
                RenameSimulatorSheet(
                    simulator: target,
                    deviceType: model.catalog.deviceType(for: target),
                    runtime: model.catalog.runtime(for: target)
                ) { name in
                    isRenamePresented = false
                    Task { await model.rename(target, name: name) }
                } onCancel: {
                    isRenamePresented = false
                }
            }
        }
        .confirmationDialog(
            eraseTitle,
            isPresented: Binding(
                get: { eraseTarget != nil },
                set: { if !$0 { eraseTarget = nil } }
            ),
            presenting: eraseTarget
        ) { target in
            Button("Erase", role: .destructive) {
                eraseTarget = nil
                Task { await model.erase(target) }
            }
        } message: { _ in
            Text("All apps and data on this simulator are deleted.")
        }
        .confirmationDialog(
            deleteTitle,
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            presenting: deleteTarget
        ) { target in
            Button("Delete", role: .destructive) {
                deleteTarget = nil
                Task { await model.delete(target) }
            }
        } message: { _ in
            Text("The simulator and all its data are removed.")
        }
        .alert(
            "Couldn't Update Simulators",
            isPresented: Binding(
                get: { model.failure != nil },
                set: { if !$0 { model.dismissFailure() } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.failure ?? "")
        }
    }

    private var eraseTitle: String {
        "Erase \u{201C}" + (eraseTarget?.name ?? "") + "\u{201D}?"
    }

    private var deleteTitle: String {
        "Delete \u{201C}" + (deleteTarget?.name ?? "") + "\u{201D}?"
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            sidebarContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 6) {
                Button {
                    isNewPresented = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("New Simulator")

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .navigationTitle("Simulators")
    }

    @ViewBuilder
    private var sidebarContent: some View {
        if case .failed(let message) = model.phase {
            failedState(message)
        } else if model.isLoaded == false {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.groups.isEmpty {
            emptyState
        } else {
            List(selection: $model.selection) {
                ForEach(model.groups) { group in
                    Section(group.runtime.name) {
                        ForEach(group.simulators) { simulator in
                            SimulatorSidebarRow(
                                simulator: simulator,
                                symbol: SimulatorCatalog.familySymbol(
                                    model.catalog.deviceType(for: simulator)?.productFamily ?? ""
                                )
                            )
                            .tag(simulator.id)
                            .contextMenu {
                                contextMenu(for: simulator)
                            }
                        }
                    }
                }
            }
            .searchable(text: $model.filter, placement: .sidebar, prompt: "Filter")
            .onDeleteCommand {
                if let selected = model.selectedSimulator {
                    deleteTarget = selected
                }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for simulator: Simulator) -> some View {
        Button(simulator.isBooted ? "Shut Down" : "Boot") {
            Task { await model.togglePower(simulator) }
        }
        Divider()
        Button("Rename…") {
            renameTarget = simulator
            isRenamePresented = true
        }
        Button("Erase…") {
            eraseTarget = simulator
        }
        Button("Delete…") {
            deleteTarget = simulator
        }
        Divider()
        Button("Copy Identifier") {
            model.copyIdentifier(simulator)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let simulator = model.selectedSimulator {
            SimulatorDetailView(
                simulator: simulator,
                deviceType: model.catalog.deviceType(for: simulator),
                runtime: model.catalog.runtime(for: simulator),
                isBusy: model.busyUDIDs.contains(simulator.id),
                onBoot: { Task { await model.togglePower(simulator) } },
                onOpen: { model.openInSimulator(simulator) },
                onRename: {
                    renameTarget = simulator
                    isRenamePresented = true
                },
                onErase: { eraseTarget = simulator },
                onDelete: { deleteTarget = simulator },
                onCopyIdentifier: { model.copyIdentifier(simulator) },
                onReveal: { model.revealData(simulator) }
            )
        } else {
            ContentUnavailableView {
                Label("No Simulator Selected", systemImage: "iphone")
            } description: {
                Text("Select a simulator to see its details.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Simulators", systemImage: "iphone.slash")
        } description: {
            Text("Simulators you create appear here.")
        } actions: {
            Button("New Simulator") {
                isNewPresented = true
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failedState(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Can't Load Simulators", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") {
                Task { await model.load() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

}

private struct SimulatorSidebarRow: View {
    let simulator: Simulator
    let symbol: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(simulator.name)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(simulator.name)
            Spacer(minLength: 4)
            if simulator.isBooted {
                Circle()
                    .fill(.green)
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.vertical, 1)
    }
}

private struct SimulatorDetailView: View {
    let simulator: Simulator
    let deviceType: SimulatorDeviceType?
    let runtime: SimulatorRuntime?
    let isBusy: Bool
    let onBoot: () -> Void
    let onOpen: () -> Void
    let onRename: () -> Void
    let onErase: () -> Void
    let onDelete: () -> Void
    let onCopyIdentifier: () -> Void
    let onReveal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            actions
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 24) {
            DevicePreview(deviceType: deviceType, height: 120)
                .frame(width: 140, height: 120)

            VStack(alignment: .leading, spacing: 14) {
                Text(simulator.name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .textSelection(.enabled)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
                    row("Model", deviceType?.name ?? "")
                    row("OS", runtime?.versionLabel ?? "")
                    row("State", simulator.stateLabel)
                    identifierRow
                    locationRow
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
                .textSelection(.enabled)
        }
    }

    private var identifierRow: some View {
        GridRow {
            Text("Identifier")
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            HStack(spacing: 6) {
                Text(simulator.id)
                    .monospaced()
                    .textSelection(.enabled)
                Button {
                    onCopyIdentifier()
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy Identifier")
            }
        }
    }

    private var locationRow: some View {
        GridRow {
            Text("Location")
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            HStack(spacing: 6) {
                Text(abbreviatedPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Button("Show in Finder") {
                    onReveal()
                }
                .controlSize(.small)
            }
        }
    }

    private var abbreviatedPath: String {
        let path = simulator.dataPath
        guard path.isEmpty == false else { return "" }
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button(action: onBoot) {
                Label(simulator.isBooted ? "Shut Down" : "Boot", systemImage: simulator.isBooted ? "stop.fill" : "play.fill")
            }
            .disabled(isBusy)

            Button(action: onOpen) {
                Label("Open in Simulator", systemImage: "iphone.gen3")
            }

            Button("Rename…", action: onRename)
            Button("Erase…", action: onErase)

            Spacer(minLength: 0)

            Button("Delete…", action: onDelete)
                .foregroundStyle(.red)
        }
        .controlSize(.regular)
    }
}
