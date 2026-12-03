import SwiftUI

struct SettingsWindow: View {
    @State private var selection = "General"

    var body: some View {
        TabView(selection: $selection) {
            GeneralSettingsView()
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
                .tag("General")

            AccountsSettingsView()
                .tabItem {
                    Label("Accounts", systemImage: "person.crop.circle")
                }
                .tag("Accounts")

            ShortcutsSettingsView()
                .tabItem {
                    Label("Shortcuts", systemImage: "keyboard")
                }
                .tag("Shortcuts")
        }
        .frame(width: 520, height: 560)
    }
}

private struct GeneralSettingsView: View {
    @AppStorage("editorFontSize") private var editorFontSize: Double = EditorFontSize.defaultEditor
    @AppStorage("terminalFontSize") private var terminalFontSize: Double = EditorFontSize.defaultTerminal
    @AppStorage("diffStyle") private var diffStyle: DiffStyle = .unified
    @AppStorage(AppIconStyle.storageKey) private var appIcon: AppIconStyle = .rose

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
            Section {
                AppIconPicker(selection: $appIcon)
            } header: {
                Text("App icon")
            } footer: {
                Text("Changes the icon in the Dock and the app switcher. Finder keeps showing Rose.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .onChange(of: appIcon) { _, style in
            style.apply()
        }
    }
}

private struct AppIconPicker: View {
    @Binding var selection: AppIconStyle

    var body: some View {
        HStack(spacing: 12) {
            ForEach(AppIconStyle.allCases) { style in
                Button {
                    selection = style
                } label: {
                    VStack(spacing: 4) {
                        Group {
                            if let image = style.image {
                                Image(nsImage: image)
                                    .resizable()
                            } else {
                                Color.secondary.opacity(0.2)
                            }
                        }
                        .frame(width: 56, height: 56)
                        .padding(4)
                        .background {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.accentColor, lineWidth: 2)
                                .opacity(selection == style ? 1 : 0)
                        }

                        Text(style.title)
                            .font(.caption)
                            .foregroundStyle(selection == style ? .primary : .secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(selection == style ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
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
