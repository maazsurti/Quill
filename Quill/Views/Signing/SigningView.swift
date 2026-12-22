import AppKit
import SwiftUI

struct SigningView: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Bindable var model: SigningModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationSplitView {
            targetList
                .navigationSplitViewColumnWidth(min: chrome.scaled(200), ideal: chrome.scaled(220))
        } detail: {
            detail
        }
        .safeAreaBar(edge: .bottom) {
            footer
        }
        .frame(minWidth: chrome.scaled(760), minHeight: chrome.height(520))
        .background(
            SelectionKeyMonitor(
                onMove: { delta, _ in moveSelection(by: delta) },
                onSelectAll: nil
            )
        )
        .task { await model.load() }
    }

    private var targetList: some View {
        List(selection: targetSelection) {
            Section("Targets") {
                ForEach(model.info.targets) { target in
                    Label {
                        Text(target.name)
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: target.kind.systemImage)
                            .frame(width: 16)
                    }
                    .tag(target)
                    .accessibilityIdentifier("signing.target.\(target.name)")
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func moveSelection(by delta: Int) {
        let targets = model.info.targets
        guard targets.isEmpty == false else { return }
        if let current = model.selectedTarget, let index = targets.firstIndex(of: current) {
            let next = max(0, min(targets.count - 1, index + delta))
            model.select(target: targets[next])
        } else if let target = delta >= 0 ? targets.first : targets.last {
            model.select(target: target)
        }
    }

    private var targetSelection: Binding<SigningTarget?> {
        Binding(
            get: { model.selectedTarget },
            set: { value in
                if let value { model.select(target: value) }
            }
        )
    }

    @ViewBuilder
    private var detail: some View {
        if model.isLoading {
            VStack(spacing: 8) {
                ProgressView()
                Text("Loading signing settings…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let target = model.selectedTarget {
            SigningDetailView(model: model, target: target)
        } else {
            PaneEmptyState(
                title: "No Signable Targets",
                systemImage: "signature",
                message: model.readOnlyNote ?? "This project has no app, extension or watch targets."
            )
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Show Profiles in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([model.profilesURL])
            }
            .buttonStyle(.glass)
            Group {
                if model.isApplying {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Saving…")
                    }
                    .foregroundStyle(.secondary)
                } else {
                    switch model.saveState {
                    case .idle:
                        EmptyView()
                    case .saved:
                        Label("Saved", systemImage: "checkmark")
                            .foregroundStyle(.secondary)
                    case let .failed(message):
                        Text(message)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                }
            }
            .font(.callout)
            Spacer(minLength: 0)
            Button("Done") { dismiss() }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

struct SigningDetailView: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Bindable var model: SigningModel
    let target: SigningTarget

    @State private var bundleIDDraft = ""
    @State private var bundleIDInvalid = false
    @FocusState private var bundleIDFocused: Bool

    private var automatic: Bool { model.isAutomatic }
    private var bundleIDAgrees: Bool { model.value("PRODUCT_BUNDLE_IDENTIFIER") != nil }

    private var certificateText: String {
        if let identity = model.appliedIdentity { return identity.name }
        return automatic ? "Automatic" : "None"
    }

    private var identitySelection: String {
        let current = model.value("CODE_SIGN_IDENTITY") ?? ""
        return current.isEmpty ? (model.appliedIdentity?.name ?? "") : current
    }

    private var profileText: String {
        guard !automatic else { return "Automatic" }
        guard let profile = model.appliedProfile else { return "None" }
        return profile.name
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: target.kind.systemImage)
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 20)
                    Text(target.name)
                        .font(.title3.weight(.semibold))
                    Spacer(minLength: 12)
                    Picker("Configuration", selection: configurationBinding) {
                        Text("All").tag(Optional<String>.none)
                        ForEach(target.configurations, id: \.self) { name in
                            Text(name).tag(Optional(name))
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("signing.configuration")
                }
                .listRowBackground(Color.clear)
            }

            Section {
                if let note = model.readOnlyNote {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("signing.readOnlyNote")
                }

                Toggle("Automatically manage signing", isOn: automaticBinding)
                    .disabled(!model.isEditable || model.isLoading || model.isApplying)
                    .accessibilityIdentifier("signing.automatic")

                LabeledContent("Team") {
                    Picker("Team", selection: teamBinding) {
                        Text("None").tag("")
                        ForEach(model.teams) { team in
                            Text(team.name).tag(team.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: chrome.scaled(280))
                    .disabled(!model.isEditable || model.isLoading || model.isApplying)
                    .accessibilityIdentifier("signing.team")
                }

                LabeledContent("Bundle Identifier") {
                    TextField("", text: $bundleIDDraft, prompt: Text(bundleIDAgrees ? "" : "Multiple values"))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .focused($bundleIDFocused)
                        .frame(width: chrome.scaled(280))
                        .disabled(!model.isEditable || model.isLoading || model.isApplying)
                        .onSubmit { commitBundleID() }
                        .onChange(of: bundleIDFocused) { _, focused in
                            if !focused { commitBundleID() }
                        }
                        .accessibilityIdentifier("signing.bundleID")
                }

                if bundleIDInvalid {
                    Text("Use letters, numbers, dots and dashes in the bundle identifier.")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Signing")
            }

            Section {
                LabeledContent("Provisioning Profile") {
                    if automatic {
                        Text(profileText)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: chrome.scaled(280), alignment: .trailing)
                    } else {
                        Picker("Provisioning Profile", selection: profileBinding) {
                            if model.appliedProfileUUID.isEmpty || model.appliedProfile == nil {
                                Text(model.appliedProfileUUID.isEmpty ? "None" : model.appliedProfileUUID)
                                    .tag(model.appliedProfileUUID)
                            }
                            ForEach(model.teamProfiles) { profile in
                                Text(profile.name).tag(profile.uuid)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: chrome.scaled(280), alignment: .trailing)
                        .disabled(!model.isEditable || model.isLoading || model.isApplying)
                        .accessibilityIdentifier("signing.profile")
                    }
                }

                LabeledContent("Signing Certificate") {
                    if automatic {
                        Text(certificateText)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: chrome.scaled(280), alignment: .trailing)
                    } else {
                        Picker("Signing Certificate", selection: identityBinding) {
                            Text(certificateText == "None" ? "None" : certificateText).tag(identitySelection)
                            ForEach(model.identities(for: model.appliedProfile)) { identity in
                                if identity.name != identitySelection {
                                    Text(identity.name).tag(identity.name)
                                }
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: chrome.scaled(280), alignment: .trailing)
                        .disabled(!model.isEditable || model.isLoading || model.isApplying)
                        .accessibilityIdentifier("signing.identity")
                    }
                }
            } header: {
                Text("Provisioning")
            }

            Section {
                SigningStatusRow(
                    title: "Signing Certificate",
                    detail: certificateText,
                    caption: model.appliedIdentity?.expiry.map {
                        "Expires \(SigningModel.dateFormatter.string(from: $0))"
                    },
                    status: model.certificateStatus(model.appliedIdentity)
                )

                SigningStatusRow(
                    title: "Provisioning Profile",
                    detail: profileDetail,
                    caption: model.appliedProfile.flatMap(profileCaption),
                    status: model.profileStatus()
                )
            } header: {
                Text("Status")
            }
        }
        .formStyle(.grouped)
        .onAppear { bundleIDDraft = model.bundleID }
        .onChange(of: model.selectedConfiguration) { bundleIDDraft = model.bundleID }
        .onChange(of: model.loadedTargets) { bundleIDDraft = model.bundleID }
        .onChange(of: model.bundleID) {
            if !bundleIDFocused { bundleIDDraft = model.bundleID }
        }
    }

    private var profileDetail: String {
        guard !automatic else { return "Automatic" }
        guard let profile = model.appliedProfile else {
            return model.appliedProfileUUID.isEmpty ? "None" : model.appliedProfileUUID
        }
        return profile.name
    }

    private func profileCaption(_ profile: SigningProfile) -> String {
        var parts = [profile.kind.rawValue]
        if let expiry = profile.expiry {
            parts.append("expires \(SigningModel.dateFormatter.string(from: expiry))")
        }
        if let count = profile.deviceCount {
            parts.append(count == 1 ? "1 device" : "\(count) devices")
        }
        return parts.joined(separator: " · ")
    }

    private var automaticBinding: Binding<Bool> {
        Binding(
            get: { automatic },
            set: { value in
                Task { await model.apply(SigningChanges(automatic: value)) }
            }
        )
    }

    private var teamBinding: Binding<String> {
        Binding(
            get: { model.teamID },
            set: { value in
                var changes = SigningChanges()
                changes.teamID = value
                Task { await model.apply(changes) }
            }
        )
    }

    private var profileBinding: Binding<String> {
        Binding(
            get: { model.appliedProfileUUID },
            set: { value in
                var changes = SigningChanges()
                changes.profileUUID = value
                Task { await model.apply(changes) }
            }
        )
    }

    private var identityBinding: Binding<String> {
        Binding(
            get: { model.value("CODE_SIGN_IDENTITY") ?? "" },
            set: { value in
                var changes = SigningChanges()
                changes.identityName = value
                Task { await model.apply(changes) }
            }
        )
    }

    private var configurationBinding: Binding<String?> {
        Binding(
            get: { model.selectedConfiguration },
            set: { model.selectedConfiguration = $0 }
        )
    }

    private func commitBundleID() {
        let trimmed = bundleIDDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "Multiple values" else {
            bundleIDDraft = model.bundleID
            bundleIDInvalid = false
            return
        }
        guard trimmed != model.bundleID else {
            bundleIDInvalid = false
            return
        }
        guard SigningModel.isValidBundleID(trimmed) else {
            bundleIDInvalid = true
            return
        }
        bundleIDInvalid = false
        var changes = SigningChanges()
        changes.bundleID = trimmed
        Task { await model.apply(changes) }
    }
}

struct SigningStatusRow: View {
    let title: String
    let detail: String
    let caption: String?
    let status: SigningStatus

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: status.systemImage)
                .foregroundStyle(tint)
                .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(detail)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                detailLine
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var detailLine: some View {
        if case let .problem(reason) = status {
            Text(reason)
                .font(.callout)
                .foregroundStyle(.red)
        } else if let caption {
            Text(caption)
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if case let .neutral(reason) = status {
            Text(reason)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var tint: Color {
        switch status {
        case .valid: .green
        case .expiring: .yellow
        case .problem: .red
        case .neutral: .secondary
        }
    }
}
