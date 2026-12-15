import SwiftUI

private enum SchemeRunTab: String, CaseIterable, Identifiable {
    case info = "Info"
    case arguments = "Arguments"
    case options = "Options"

    var id: String { rawValue }
}

struct SchemeRunPane: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Binding var draft: SchemeDraft
    @State private var tab: SchemeRunTab = .info
    @State private var selectedArgumentID: UUID?
    @State private var selectedVariableID: UUID?

    private var options: [String] {
        draft.configurations.isEmpty ? ["Debug", "Release"] : draft.configurations
    }

    var body: some View {
        VStack(spacing: 12) {
            SchemeSettingRow("Build Configuration") {
                Picker("", selection: $draft.runConfiguration) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .frame(width: chrome.scaled(200))
            }

            Picker("", selection: $tab) {
                ForEach(SchemeRunTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: chrome.scaled(300))

            Group {
                switch tab {
                case .info:
                    VStack(alignment: .leading, spacing: 12) {
                        SchemeSettingRow("Executable") {
                            Text(draft.executableName)
                                .foregroundStyle(.secondary)
                        }
                        Toggle("Debug executable", isOn: $draft.debugExecutable)
                            .font(chrome.font(12))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                case .arguments:
                    argumentsTab
                case .options:
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Use custom working directory", isOn: $draft.useCustomWorkingDirectory)
                            .font(chrome.font(12))
                        SchemeSettingRow("Working Directory") {
                            TextField("", text: $draft.workingDirectory)
                                .textFieldStyle(.roundedBorder)
                                .disabled(!draft.useCustomWorkingDirectory)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(20)
        .disabled(draft.isPackage)
    }

    private var argumentsTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Arguments Passed On Launch")
                    .font(chrome.font(12, weight: .semibold))
                Table($draft.arguments, selection: $selectedArgumentID) {
                    TableColumn("") { argument in
                        Toggle("", isOn: Binding(get: { argument.wrappedValue.isEnabled }, set: { argument.wrappedValue.isEnabled = $0 }))
                            .labelsHidden()
                    }
                    .width(28)
                    TableColumn("Argument") { argument in
                        TextField("", text: Binding(get: { argument.wrappedValue.name }, set: { argument.wrappedValue.name = $0 }))
                            .textFieldStyle(.plain)
                    }
                }
                .tableStyle(.inset)
                .frame(height: chrome.height(120))
                rowButtons(addLabel: "Add Argument", removeLabel: "Remove Argument") {
                    draft.arguments.append(SchemeArgument(name: "", isEnabled: true))
                    selectedArgumentID = draft.arguments.last?.id
                } remove: {
                    guard let selectedArgumentID else { return }
                    draft.arguments.removeAll { $0.id == selectedArgumentID }
                    self.selectedArgumentID = nil
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Environment Variables")
                    .font(chrome.font(12, weight: .semibold))
                Table($draft.environmentVariables, selection: $selectedVariableID) {
                    TableColumn("") { variable in
                        Toggle("", isOn: Binding(get: { variable.wrappedValue.isEnabled }, set: { variable.wrappedValue.isEnabled = $0 }))
                            .labelsHidden()
                    }
                    .width(28)
                    TableColumn("Name") { variable in
                        TextField("", text: Binding(get: { variable.wrappedValue.key }, set: { variable.wrappedValue.key = $0 }))
                            .textFieldStyle(.plain)
                    }
                    TableColumn("Value") { variable in
                        TextField("", text: Binding(get: { variable.wrappedValue.value }, set: { variable.wrappedValue.value = $0 }))
                            .textFieldStyle(.plain)
                    }
                }
                .tableStyle(.inset)
                .frame(height: chrome.height(120))
                rowButtons(addLabel: "Add Environment Variable", removeLabel: "Remove Environment Variable") {
                    draft.environmentVariables.append(SchemeEnvironmentVariable(key: "", value: "", isEnabled: true))
                    selectedVariableID = draft.environmentVariables.last?.id
                } remove: {
                    guard let selectedVariableID else { return }
                    draft.environmentVariables.removeAll { $0.id == selectedVariableID }
                    self.selectedVariableID = nil
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rowButtons(addLabel: String, removeLabel: String, add: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button { add() } label: { Image(systemName: "plus") }
                .buttonStyle(.glass)
                .buttonBorderShape(.roundedRectangle(radius: 5))
                .help(addLabel)
                .accessibilityLabel(addLabel)
            Button { remove() } label: { Image(systemName: "minus") }
                .buttonStyle(.glass)
                .buttonBorderShape(.roundedRectangle(radius: 5))
                .help(removeLabel)
                .accessibilityLabel(removeLabel)
            Spacer(minLength: 0)
        }
    }
}

struct SchemeTestPane: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Binding var draft: SchemeDraft

    private var options: [String] {
        draft.configurations.isEmpty ? ["Debug", "Release"] : draft.configurations
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SchemeSettingRow("Build Configuration") {
                Picker("", selection: $draft.testConfiguration) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .frame(width: chrome.scaled(200))
            }
            Text("Test Plan")
                .font(chrome.font(12, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(draft.testItems, id: \.self) { item in
                        Text(item)
                            .font(chrome.font(12))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(20)
        .disabled(draft.isPackage)
    }
}

struct SchemeProfilePane: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Binding var draft: SchemeDraft

    private var options: [String] {
        draft.configurations.isEmpty ? ["Debug", "Release"] : draft.configurations
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SchemeSettingRow("Build Configuration") {
                Picker("", selection: $draft.profileConfiguration) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .frame(width: chrome.scaled(200))
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .disabled(draft.isPackage)
    }
}

struct SchemeAnalyzePane: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Binding var draft: SchemeDraft

    private var options: [String] {
        draft.configurations.isEmpty ? ["Debug", "Release"] : draft.configurations
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SchemeSettingRow("Build Configuration") {
                Picker("", selection: $draft.analyzeConfiguration) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .frame(width: chrome.scaled(200))
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .disabled(draft.isPackage)
    }
}

struct SchemeArchivePane: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Binding var draft: SchemeDraft

    private var options: [String] {
        draft.configurations.isEmpty ? ["Debug", "Release"] : draft.configurations
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SchemeSettingRow("Build Configuration") {
                Picker("", selection: $draft.archiveConfiguration) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .frame(width: chrome.scaled(200))
            }
            Toggle("Reveal Archive in Organizer", isOn: $draft.revealArchiveInOrganizer)
                .font(chrome.font(12))
            Spacer(minLength: 0)
        }
        .padding(20)
        .disabled(draft.isPackage)
    }
}