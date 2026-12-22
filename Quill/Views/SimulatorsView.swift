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
    @State private var eraseTargets: [Simulator]?
    @State private var deleteTargets: [Simulator]?
    @State private var copiedSimulatorID: String?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: chrome.scaled(320), ideal: chrome.scaled(350))
        } detail: {
            detail
        }
        .frame(minWidth: chrome.scaled(820), minHeight: chrome.height(440))
        .background(
            SelectionKeyMonitor(
                onMove: { delta, extending in
                    model.moveSelection(by: delta, extending: extending)
                },
                onSelectAll: {
                    model.selectAll()
                }
            )
        )
        .onChange(of: model.selection) { _, _ in
            model.noteUserSelectionChange()
        }
        .background(WindowSizer(size: NSSize(width: chrome.scaled(980), height: chrome.height(560)), minimumSize: NSSize(width: chrome.scaled(820), height: chrome.height(440))))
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
                get: { eraseTargets != nil },
                set: { if !$0 { eraseTargets = nil } }
            ),
            presenting: eraseTargets
        ) { targets in
            Button("Erase", role: .destructive) {
                eraseTargets = nil
                Task { await model.erase(targets) }
            }
        } message: { targets in
            Text(
                targets.count == 1
                    ? "All apps and data on this simulator are deleted."
                    : "All apps and data on these simulators are deleted."
            )
        }
        .confirmationDialog(
            deleteTitle,
            isPresented: Binding(
                get: { deleteTargets != nil },
                set: { if !$0 { deleteTargets = nil } }
            ),
            presenting: deleteTargets
        ) { targets in
            Button("Delete", role: .destructive) {
                deleteTargets = nil
                Task { await model.delete(targets) }
            }
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("simulator.delete.confirm")
        } message: { targets in
            Text(
                targets.count == 1
                    ? "The simulator and all its data are removed."
                    : "These simulators and all their data are removed."
            )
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
        guard let targets = eraseTargets else { return "" }
        if targets.count == 1, let target = targets.first {
            return "Erase \u{201C}" + target.name + "\u{201D}?"
        }
        return "Erase \(targets.count) Simulators?"
    }

    private var deleteTitle: String {
        guard let targets = deleteTargets else { return "" }
        if targets.count == 1, let target = targets.first {
            return "Delete \u{201C}" + target.name + "\u{201D}?"
        }
        return "Delete \(targets.count) Simulators?"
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
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
                .fixedSize()
                .help("New Simulator")
                .accessibilityIdentifier("simulators.new")

                if model.isLoaded && model.groups.isEmpty == false {
                    Button(model.allVisibleSelected ? "Deselect All" : "Select All") {
                        if model.allVisibleSelected {
                            model.deselectAll()
                        } else {
                            model.selectAll()
                        }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("simulators.selectAll")
                }

                Spacer(minLength: 0)

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, chrome.scaled(9))
        }
        .navigationTitle("Simulators")
        .searchable(text: $model.filter, placement: .sidebar, prompt: "Filter")
        .onDeleteCommand {
            let targets = model.selectedSimulators
            guard targets.isEmpty == false else { return }
            deleteTargets = targets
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
        if model.selection.contains(simulator.id), model.selection.count > 1 {
            let targets = model.selectedSimulators
            if targets.contains(where: { $0.isBooted == false }) {
                Button("Boot \(targets.count) Simulators") {
                    Task { await model.boot(targets.filter { $0.isBooted == false }) }
                }
            }
            if targets.contains(where: \.isBooted) {
                Button("Shut Down \(targets.count) Simulators") {
                    Task { await model.shutdown(targets.filter(\.isBooted)) }
                }
            }
            Divider()
            Button("Erase \(targets.count) Simulators…") {
                eraseTargets = targets
            }
            Button("Delete \(targets.count) Simulators…") {
                deleteTargets = targets
            }
        } else {
            Button(simulator.isBooted ? "Shut Down" : "Boot") {
                Task { await model.togglePower(simulator) }
            }
            Divider()
            Button("Rename…") {
                renameTarget = simulator
                isRenamePresented = true
            }
            Button("Erase…") {
                eraseTargets = [simulator]
            }
            Button("Delete…") {
                deleteTargets = [simulator]
            }
            Divider()
            Button("Copy Identifier") {
                copyIdentifier(simulator)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        let selected = model.selectedSimulators
        if selected.count > 1 {
            MultipleSimulatorsDetailView(
                simulators: selected,
                isBusy: selected.contains { model.busyUDIDs.contains($0.id) },
                onBoot: { Task { await model.boot(selected.filter { $0.isBooted == false }) } },
                onShutdown: { Task { await model.shutdown(selected.filter(\.isBooted)) } },
                onErase: { eraseTargets = selected },
                onDelete: { deleteTargets = selected }
            )
        } else if let simulator = model.selectedSimulator {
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
                onErase: { eraseTargets = [simulator] },
                onDelete: { deleteTargets = [simulator] },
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
        .padding(.vertical, chrome.scaled(3))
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
        HStack(alignment: .top, spacing: 20) {
            DevicePreview(deviceType: deviceType, height: 112)
                .frame(width: 112, height: 112)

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
                    .lineLimit(1)
                    .textSelection(.enabled)
                    .layoutPriority(1)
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
                .fixedSize()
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
            .fixedSize()

            Button(action: onOpen) {
                Label("Open in Simulator", systemImage: "iphone.gen3")
            }
            .fixedSize()

            Button("Rename…", action: onRename)
                .fixedSize()
            Button("Erase…", action: onErase)
                .fixedSize()

            Spacer(minLength: 0)

            Button("Delete…", action: onDelete)
                .foregroundStyle(.red)
                .fixedSize()
                .accessibilityIdentifier("simulator.delete")
        }
        .lineLimit(1)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.regular)
    }
}

private struct MultipleSimulatorsDetailView: View {
    let simulators: [Simulator]
    let isBusy: Bool
    let onBoot: () -> Void
    let onShutdown: () -> Void
    let onErase: () -> Void
    let onDelete: () -> Void

    private var bootedCount: Int {
        simulators.filter(\.isBooted).count
    }

    private var shutdownCount: Int {
        simulators.count - bootedCount
    }

    private var summary: String {
        if bootedCount == simulators.count {
            return "All are booted."
        }
        if bootedCount == 0 {
            return "All are shut down."
        }
        return "\(bootedCount) booted, \(shutdownCount) shut down."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(simulators.count) Simulators Selected")
                    .font(.title2.weight(.semibold))
                Text(summary)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                if shutdownCount > 0 {
                    Button(action: onBoot) {
                        if isBusy {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Working…")
                            }
                        } else {
                            Label("Boot", systemImage: "play.fill")
                        }
                    }
                    .disabled(isBusy)
                    .fixedSize()
                }

                if bootedCount > 0 {
                    Button(action: onShutdown) {
                        Label("Shut Down", systemImage: "stop.fill")
                    }
                    .disabled(isBusy)
                    .fixedSize()
                }

                Button("Erase…", action: onErase)
                    .disabled(isBusy)
                    .fixedSize()

                Spacer(minLength: 0)

                Button("Delete…", action: onDelete)
                    .foregroundStyle(.red)
                    .disabled(isBusy)
                    .fixedSize()
                    .accessibilityIdentifier("simulator.delete")
            }
            .lineLimit(1)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
