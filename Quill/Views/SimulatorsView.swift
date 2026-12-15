import AppKit
import SwiftUI

struct SimulatorsView: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var model = SimulatorListModel()
    @State private var isNewPresented = false
    @State private var isRenamePresented = false
    @State private var renameTarget: Simulator?
    @State private var eraseTarget: Simulator?
    @State private var deleteTarget: Simulator?
    @State private var copiedSimulatorID: String?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: chrome.scaled(340), ideal: chrome.scaled(380))
        } detail: {
            detail
        }
        .frame(minWidth: chrome.scaled(760), minHeight: chrome.height(440))
        .background(WindowSizer(size: NSSize(width: chrome.scaled(900), height: chrome.height(560)), minimumSize: NSSize(width: chrome.scaled(760), height: chrome.height(440))))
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
            .accessibilityIdentifier("simulator.delete.confirm")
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

    private func copyIdentifier(_ simulator: Simulator) {
        guard model.copyIdentifier(simulator) else { return }
        copiedSimulatorID = simulator.id
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copiedSimulatorID == simulator.id {
                copiedSimulatorID = nil
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            sidebarContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 8) {
                Button {
                    isNewPresented = true
                } label: {
                    Text("Create Simulator")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
                .help("New Simulator")
                .accessibilityIdentifier("simulators.new")

                Spacer(minLength: 0)

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, chrome.scaled(9))
        }
        .navigationTitle("Simulators")
        .searchable(text: $model.filter, placement: .sidebar, prompt: "Filter")
        .onDeleteCommand {
            if let selected = model.selectedSimulator {
                deleteTarget = selected
            }
        }
    }

    @ViewBuilder
    private var sidebarContent: some View {
        if case .failed(let message) = model.phase {
            failedState(message)
        } else if model.isLoaded == false {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.groups.isEmpty {
            if model.filter.trimmingCharacters(in: .whitespaces).isEmpty {
                emptyState
            } else {
                PaneEmptyState(
                    title: "No Matches",
                    systemImage: "magnifyingglass",
                    message: "Try a different filter."
                )
            }
        } else {
            List(selection: $model.selection) {
                ForEach(model.groups) { group in
                    Section(group.runtime.name) {
                        ForEach(group.simulators) { simulator in
                            SimulatorSidebarRow(
                                simulator: simulator,
                                symbol: SimulatorCatalog.familySymbol(
                                    model.catalog.deviceType(for: simulator)?.productFamily ?? ""
                                ),
                                osVersion: model.catalog.runtime(for: simulator)?.name ?? "",
                                isBusy: model.busyUDIDs.contains(simulator.id),
                                isCopied: copiedSimulatorID == simulator.id,
                                onTogglePower: { Task { await model.togglePower(simulator) } }
                            )
                            .tag(simulator.id)
                            .contextMenu {
                                contextMenu(for: simulator)
                            }
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: model.catalog.devices.count)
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
            copyIdentifier(simulator)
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
                isCopied: copiedSimulatorID == simulator.id,
                onBoot: { Task { await model.togglePower(simulator) } },
                onOpen: { model.openInSimulator(simulator) },
                onRename: {
                    renameTarget = simulator
                    isRenamePresented = true
                },
                onErase: { eraseTarget = simulator },
                onDelete: { deleteTarget = simulator },
                onCopyIdentifier: { copyIdentifier(simulator) },
                onReveal: { model.revealData(simulator) }
            )
        } else {
            PaneEmptyState(
                title: "No Simulator Selected",
                systemImage: "iphone",
                message: "Select a simulator to see its details."
            )
        }
    }

    private var emptyState: some View {
        PaneEmptyState(
            title: "No Simulators",
            systemImage: "iphone.slash",
            message: "Simulators you create appear here."
        ) {
            Button("New Simulator") {
                isNewPresented = true
            }
        }
    }

    private func failedState(_ message: String) -> some View {
        PaneEmptyState(
            title: "Can't Load Simulators",
            systemImage: "exclamationmark.triangle",
            message: message
        ) {
            Button("Try Again") {
                Task { await model.load() }
            }
        }
    }

}

private struct SimulatorSidebarRow: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let simulator: Simulator
    let symbol: String
    let osVersion: String
    let isBusy: Bool
    let isCopied: Bool
    let onTogglePower: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(simulator.name)
                    .font(chrome.font(13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(simulator.name)
                Text(osVersion)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            stateLabel

            if isCopied {
                Image(systemName: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .accessibilityLabel("Copied")
            }

            Button(action: onTogglePower) {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Text(simulator.isBooted ? "Shut Down" : "Boot")
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .disabled(isBusy)
        }
        .padding(.vertical, chrome.scaled(9))
        .padding(.horizontal, 4)
        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
        .accessibilityIdentifier("simulator.row")
    }

    @ViewBuilder
    private var stateLabel: some View {
        if simulator.isBooted {
            HStack(spacing: 5) {
                Circle()
                    .fill(.green)
                    .frame(width: 6, height: 6)
                Text("Booted")
            }
            .font(.caption2)
            .foregroundStyle(.green)
        } else if simulator.state.caseInsensitiveCompare("Booting") == .orderedSame {
            HStack(spacing: 5) {
                Image(systemName: "circle.fill")
                    .foregroundStyle(.orange)
                    .symbolEffect(.pulse, options: .repeating, isActive: reduceMotion == false)
                Text("Booting")
            }
            .font(.caption2)
            .foregroundStyle(.orange)
        } else if simulator.state.caseInsensitiveCompare("Shutdown") == .orderedSame {
            Text("Shut Down")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        } else {
            Text("Unknown")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}

private struct SimulatorDetailView: View {
    let simulator: Simulator
    let deviceType: SimulatorDeviceType?
    let runtime: SimulatorRuntime?
    let isBusy: Bool
    let isCopied: Bool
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
                    if let modelName = deviceType?.name, modelName.isEmpty == false {
                        row("Model", modelName)
                    }
                    if let osName = runtime?.versionLabel, osName.isEmpty == false {
                        row("OS", osName)
                    }
                    row("State", stateText)
                    identifierRow
                    if simulator.dataPath.isEmpty == false {
                        locationRow
                    }
                }
            }
        }
    }

    private var stateText: String {
        switch simulator.state.lowercased() {
        case "booted":
            return "Booted"
        case "booting":
            return "Booting"
        case "shutdown":
            return "Shut Down"
        default:
            return "Unknown"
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
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(isCopied ? Color.green : Color.primary)
                }
                .buttonStyle(.borderless)
                .contentShape(Rectangle())
                .help("Copy Identifier")
                .accessibilityLabel(isCopied ? "Copied" : "Copy identifier")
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
                .controlSize(.regular)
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
                if isBusy {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Working…")
                    }
                } else {
                    Label(simulator.isBooted ? "Shut Down" : "Boot", systemImage: simulator.isBooted ? "stop.fill" : "play.fill")
                }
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
                .accessibilityIdentifier("simulator.delete")
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.regular)
    }
}
