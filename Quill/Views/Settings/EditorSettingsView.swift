import SwiftUI

struct EditorSettingsView: View {
    @AppStorage("editorFontSize") private var editorFontSize: Double = EditorFontSize.defaultEditor
    @AppStorage("terminalFontSize") private var terminalFontSize: Double = EditorFontSize.defaultTerminal

    var body: some View {
        Form {
            Section {
                LabeledContent("Editor font size") {
                    FontSizeControl(value: $editorFontSize)
                }

                LabeledContent("Terminal font size") {
                    FontSizeControl(value: $terminalFontSize)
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

private struct FontSizeControl: View {
    @Binding var value: Double

    var body: some View {
        Stepper(value: binding, in: EditorFontSize.minimum...EditorFontSize.maximum, step: EditorFontSize.step) {
            Text("\(Int(value)) pt")
                .monospacedDigit()
        }
        .fixedSize()
    }

    private var binding: Binding<Double> {
        Binding(
            get: { EditorFontSize.clamp(value) },
            set: { value = EditorFontSize.clamp($0) }
        )
    }
}
