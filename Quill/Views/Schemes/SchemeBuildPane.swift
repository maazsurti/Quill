import SwiftUI

struct SchemeBuildPane: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Binding var draft: SchemeDraft
    @State private var selectedTargetID: String?
    @State private var filter = ""

    private var filteredTargets: [SchemeBuildTarget] {
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return draft.targets }
        return draft.targets.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }

    private var addableTargets: [SchemeTarget] {
        let existing = Set(draft.targets.map { $0.id })
        return draft.availableTargets.filter { !existing.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SchemeSettingRow("Build Order") {
                    Picker("Build Order", selection: $draft.manualBuildOrder) {
                        Text("Dependency Order").tag(false)
                        Text("Manual Order (Deprecated)").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.radioGroup)
                }

                SchemeSettingRow("Build Options") {
                    Toggle("Find Implicit Dependencies", isOn: $draft.findImplicitDependencies)
                        .font(chrome.font(12))
                }

                SchemeSettingRow("Override Architectures") {
                    Picker("Override Architectures", selection: $draft.architecture) {
                        ForEach(SchemeArchitecture.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: chrome.scaled(220), alignment: .leading)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Targets")
                        .font(chrome.font(12, weight: .semibold))
                    Table(filteredTargets, selection: $selectedTargetID) {
                        TableColumn("") { target in
                            Image(systemName: draft.availableTargets.first { $0.id == target.id }?.kind.systemImage ?? "app")
                                .foregroundStyle(.secondary)
                        }
                        .width(24)
                        TableColumn("Target") { target in
                            Text(target.name)
                                .lineLimit(1)
                        }
                        TableColumn("Analyze") { target in
                            flagControl(for: target.id, keyPath: \.analyze)
                        }
                        .width(56)
                        TableColumn("Test") { target in
                            flagControl(for: target.id, keyPath: \.test)
                        }
                        .width(48)
                        TableColumn("Run") { target in
                            flagControl(for: target.id, keyPath: \.run)
                        }
                        .width(48)
                        TableColumn("Profile") { target in
                            flagControl(for: target.id, keyPath: \.profile)
                        }
                        .width(56)
                        TableColumn("Archive") { target in
                            flagControl(for: target.id, keyPath: \.archive)
                        }
                        .width(56)
                    }
                    .tableStyle(.inset)
                    .frame(height: chrome.height(170))

                    HStack(spacing: 6) {
                        Menu {
                            ForEach(addableTargets) { target in
                                Button(target.name) { add(target) }
                            }
                        } label: {
                            Image(systemName: "plus")
                        }
                        .disabled(addableTargets.isEmpty)
                        .help("Add Target")
                        .accessibilityLabel("Add Target")

                        Button {
                            removeSelected()
                        } label: {
                            Image(systemName: "minus")
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.roundedRectangle(radius: 5))
                        .disabled(selectedTargetID == nil)
                        .help("Remove Target")
                        .accessibilityLabel("Remove Target")

                        TextField("Filter", text: $filter)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: chrome.scaled(160))
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(draft.isPackage)
    }

    private func flagControl(for id: String, keyPath: WritableKeyPath<SchemeBuildTarget, Bool>) -> some View {
        Toggle("", isOn: Binding(
            get: { draft.targets.first { $0.id == id }?[keyPath: keyPath] ?? false },
            set: { value in
                guard let index = draft.targets.firstIndex(where: { $0.id == id }) else { return }
                draft.targets[index][keyPath: keyPath] = value
            }
        ))
        .labelsHidden()
    }

    private func add(_ target: SchemeTarget) {
        draft.targets.append(SchemeBuildTarget(
            id: target.id,
            name: target.name,
            kind: target.kind,
            analyze: true,
            test: false,
            run: true,
            profile: true,
            archive: true
        ))
        selectedTargetID = target.id
    }

    private func removeSelected() {
        guard let selectedTargetID else { return }
        draft.targets.removeAll { $0.id == selectedTargetID }
        self.selectedTargetID = nil
    }
}

struct SchemeSettingRow<Content: View>: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(chrome.font(12))
                .foregroundStyle(label.isEmpty ? .clear : .primary)
                .frame(width: chrome.scaled(148), alignment: .trailing)
            content
            Spacer(minLength: 0)
        }
    }
}