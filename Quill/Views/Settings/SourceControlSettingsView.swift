import SwiftUI

struct SourceControlSettingsView: View {
    @AppStorage("diffStyle") private var diffStyle: DiffStyle = .unified

    var body: some View {
        Form {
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
    }
}
