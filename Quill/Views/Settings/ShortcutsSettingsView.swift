import SwiftUI

struct ShortcutsSettingsView: View {
    @Environment(ShortcutStore.self) private var store

    var body: some View {
        Form {
            ForEach(ShortcutGroup.allCases) { group in
                let actions = ShortcutAction.allCases.filter { $0.group == group }
                if !actions.isEmpty {
                    Section(group.title) {
                        ForEach(actions) { action in
                            LabeledContent(action.title) {
                                ShortcutRecorder(action: action, store: store)
                            }
                        }
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Restore Defaults") {
                        store.restoreDefaults()
                    }
                    .disabled(store.overrides.isEmpty)
                }
            } footer: {
                Text("Click a shortcut, then press the new keys. Escape cancels and Delete clears it. Shortcuts owned by the system or by macOS text editing can be changed in System Settings › Keyboard › Keyboard Shortcuts › App Shortcuts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
