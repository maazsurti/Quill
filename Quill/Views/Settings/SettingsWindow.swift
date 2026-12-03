import SwiftUI

struct SettingsWindow: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            ShortcutsSettingsView()
                .tabItem {
                    Label("Shortcuts", systemImage: "keyboard")
                }
        }
        .frame(width: 520, height: 430)
    }
}

private struct GeneralSettingsView: View {
    @AppStorage("editorFontSize") private var editorFontSize: Double = EditorFontSize.defaultEditor
    @AppStorage("terminalFontSize") private var terminalFontSize: Double = EditorFontSize.defaultTerminal
    @AppStorage("diffStyle") private var diffStyle: DiffStyle = .unified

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

            Section {
                Picker("Diff style", selection: $diffStyle) {
                    ForEach(DiffStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Changes")
            } footer: {
                Text("How changed files open in the Changes and History views.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

private struct FontSizeControl: View {
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 8) {
            Stepper(value: binding, in: EditorFontSize.minimum...EditorFontSize.maximum, step: EditorFontSize.step) {
                Text("\(Int(value)) pt")
                    .monospacedDigit()
            }
            .fixedSize()
        }
    }

    private var binding: Binding<Double> {
        Binding(
            get: { EditorFontSize.clamp(value) },
            set: { value = EditorFontSize.clamp($0) }
        )
    }
}
