import SwiftUI

struct EditorSettingsView: View {
    @AppStorage("editorFontSize") private var editorFontSize: Double = EditorFontSize.defaultEditor
    @AppStorage("terminalFontSize") private var terminalFontSize: Double = EditorFontSize.defaultTerminal

    var body: some View {
        Form {
            Section {
                LabeledContent("Editor font size") {
                    FontSizeControl(
                        value: $editorFontSize,
                        range: EditorFontSize.minimum...EditorFontSize.maximum,
                        step: EditorFontSize.step
                    )
                }

                LabeledContent("Terminal font size") {
                    FontSizeControl(
                        value: $terminalFontSize,
                        range: EditorFontSize.minimum...EditorFontSize.maximum,
                        step: EditorFontSize.step
                    )
                }
            } header: {
                Text("Fonts")
            } footer: {
                Text("The editor size also changes with Bigger, Smaller and Actual Size in the View menu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
