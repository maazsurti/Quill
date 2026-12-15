import AppKit
import SwiftUI

struct NewSimulatorSheet: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let catalog: SimulatorCatalog
    let onCreate: (String, SimulatorDeviceType, SimulatorRuntime) async throws -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var platform = "iOS"
    @State private var name = ""
    @State private var deviceTypeID = ""
    @State private var runtimeID = ""
    @State private var hasEditedName = false
    @State private var isCreating = false
    @State private var failure: String?
    @State private var optimisticType: SimulatorDeviceType?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Simulator")
                .font(chrome.font(15, weight: .semibold))

            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 8) {
                    DevicePreview(deviceType: selectedDeviceType, height: 150)
                        .frame(width: 170, height: 150)
                    Text(selectedDeviceType?.name ?? " ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(width: 160)

                Form {
                    if catalog.platforms.count > 1 {
                        Picker("Platform", selection: $platform) {
                            ForEach(catalog.platforms, id: \.self) { value in
                                Text(platformTitle(value)).tag(value)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    TextField("Name", text: $name)
                        .accessibilityIdentifier("simulator.name")

                    Picker("Device Type", selection: $deviceTypeID) {
                        ForEach(families, id: \.self) { family in
                            Section(SimulatorCatalog.familyTitle(family)) {
                                ForEach(deviceTypes(for: family)) { deviceType in
                                    Label(deviceType.name, systemImage: SimulatorCatalog.familySymbol(family))
                                        .tag(deviceType.identifier)
                                }
                            }
                        }
                    }

                    Picker("OS Version", selection: $runtimeID) {
                        ForEach(compatibleRuntimes) { runtime in
                            Text(runtime.versionLabel).tag(runtime.identifier)
                        }
                    }
                }
                .formStyle(.grouped)
            }

            if let failure {
                Text(failure)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)

                if isCreating {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("Create") {
                    create()
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .disabled(isInvalid || isCreating)
                .accessibilityIdentifier("simulator.create")
            }
        }
        .padding(20)
        .frame(width: chrome.scaled(560))
        .onAppear(perform: setUp)
        .onChange(of: platform) { _, _ in
            applyDefaults(for: platform)
        }
        .onChange(of: deviceTypeID) { previous, current in
            guard previous != current else { return }
            if hasEditedName == false {
                name = deviceTypeName(current)
            }
            if compatibleRuntimes.contains(where: { $0.identifier == runtimeID }) == false {
                runtimeID = compatibleRuntimes.first?.identifier ?? ""
            }
        }
        .onChange(of: name) { previous, current in
            let expected = deviceTypeName(deviceTypeID)
            if current != expected {
                hasEditedName = true
            } else if previous != current {
                hasEditedName = false
            }
        }
    }

    private func platformTitle(_ value: String) -> String {
        value
    }

    private var selectedDeviceType: SimulatorDeviceType? {
        catalog.deviceTypes.first { $0.identifier == deviceTypeID } ?? optimisticType
    }

    private var families: [String] {
        catalog.families(for: platform)
    }

    private func deviceTypes(for family: String) -> [SimulatorDeviceType] {
        catalog.deviceTypes(for: platform).filter { $0.productFamily == family }
    }

    private var deviceType: SimulatorDeviceType? {
        catalog.deviceTypes.first { $0.identifier == deviceTypeID }
    }

    private var compatibleRuntimes: [SimulatorRuntime] {
        guard deviceTypeID.isEmpty == false else { return catalog.runtimes(for: platform) }
        return catalog.runtimes(forDeviceType: deviceTypeID, platform: platform)
    }

    private var selectedRuntime: SimulatorRuntime? {
        compatibleRuntimes.first { $0.identifier == runtimeID }
    }

    private var isInvalid: Bool {
        name.trimmingCharacters(in: .whitespaces).isEmpty || deviceType == nil || selectedRuntime == nil
    }

    private func deviceTypeName(_ identifier: String) -> String {
        catalog.deviceTypes.first { $0.identifier == identifier }?.name ?? ""
    }

    private func setUp() {
        let platforms = catalog.platforms
        let initial = platforms.contains("iOS") ? "iOS" : (platforms.first ?? "iOS")
        platform = initial
        applyDefaults(for: initial)
    }

    private func applyDefaults(for platform: String) {
        let types = catalog.deviceTypes(for: platform)
        let preferred = types.first { $0.productFamily == "iPhone" && $0.name.contains("Pro") && $0.name.contains("Max") == false }
            ?? types.first { $0.productFamily == "iPhone" }
            ?? types.first
        guard let preferred else {
            deviceTypeID = ""
            runtimeID = ""
            return
        }
        optimisticType = preferred
        deviceTypeID = preferred.identifier
        name = preferred.name
        hasEditedName = false
        runtimeID = catalog.runtimes(forDeviceType: preferred.identifier, platform: platform).first?.identifier ?? ""
    }

    private func create() {
        guard let deviceType, let runtime = selectedRuntime else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard trimmed.isEmpty == false else { return }
        isCreating = true
        failure = nil
        Task {
            do {
                try await onCreate(trimmed, deviceType, runtime)
                dismiss()
            } catch {
                failure = error.localizedDescription
                isCreating = false
            }
        }
    }
}

struct RenameSimulatorSheet: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let simulator: Simulator
    let deviceType: SimulatorDeviceType?
    let runtime: SimulatorRuntime?
    let onRename: (String) -> Void
    let onCancel: () -> Void

    @State private var name: String

    init(
        simulator: Simulator,
        deviceType: SimulatorDeviceType?,
        runtime: SimulatorRuntime?,
        onRename: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.simulator = simulator
        self.deviceType = deviceType
        self.runtime = runtime
        self.onRename = onRename
        self.onCancel = onCancel
        _name = State(initialValue: simulator.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Simulator")
                .font(chrome.font(15, weight: .semibold))

            HStack(alignment: .top, spacing: 20) {
                DevicePreview(deviceType: deviceType, height: 90)
                    .frame(width: 110, height: 90)

                Form {
                    TextField("Name", text: $name)
                    if let deviceTypeName = deviceType?.name, deviceTypeName.isEmpty == false {
                        LabeledContent("Model") {
                            Text(deviceTypeName)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    if let osName = runtime?.versionLabel, osName.isEmpty == false {
                        LabeledContent("OS") {
                            Text(osName)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .formStyle(.grouped)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                Button("Rename") {
                    onRename(name.trimmingCharacters(in: .whitespaces))
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: chrome.scaled(480))
    }
}
