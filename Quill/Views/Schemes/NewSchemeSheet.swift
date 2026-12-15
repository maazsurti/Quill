import SwiftUI

struct NewSchemeSheet: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Bindable var controller: WorkspaceController
    @Environment(\.dismiss) private var dismiss
    @State private var targets: [SchemeTarget] = []
    @State private var selectedTargetID: String?
    @State private var name = ""
    @State private var message: String?
    @State private var hasLoaded = false

    private var selectedTarget: SchemeTarget? {
        targets.first { $0.id == selectedTargetID }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Target")
                    .frame(width: chrome.scaled(58), alignment: .trailing)
                Picker("", selection: $selectedTargetID) {
                    ForEach(targets) { target in
                        HStack(spacing: 6) {
                            Image(systemName: target.kind.systemImage)
                            Text(target.name)
                        }
                        .tag(target.id as String?)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: selectedTargetID) { _, value in
                    if let target = targets.first(where: { $0.id == value }) {
                        name = target.name
                    }
                }
            }

            if hasLoaded, targets.isEmpty {
                Text("No targets available")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, chrome.scaled(66))
            }

            HStack(alignment: .firstTextBaseline) {
                Text("Name")
                    .frame(width: chrome.scaled(58), alignment: .trailing)
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .safeAreaBar(edge: .bottom) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }
                    .buttonStyle(.glass)
                Button("OK") { create() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedTarget == nil)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .frame(minWidth: chrome.scaled(420), minHeight: chrome.height(150))
        .onAppear {
            guard let container = controller.container else {
                hasLoaded = true
                return
            }
            targets = SchemeFileService.targets(in: container)
            selectedTargetID = targets.first?.id
            name = targets.first?.name ?? ""
            hasLoaded = true
        }
        .alert(
            "Scheme Error",
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func create() {
        guard let container = controller.container, let target = selectedTarget else { return }
        let schemeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !schemeName.isEmpty else { return }
        var draft = SchemeFileService.draft(for: target, in: container)
        draft.name = schemeName
        do {
            _ = try SchemeFileService.write(draft, info: nil, in: container)
        } catch {
            message = error.localizedDescription
            return
        }
        Task {
            await controller.reloadSchemes(selecting: schemeName)
            dismiss()
        }
    }
}