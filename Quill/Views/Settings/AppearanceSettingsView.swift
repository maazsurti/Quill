import SwiftUI

struct AppearanceSettingsView: View {
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .system
    @AppStorage(AppIconStyle.storageKey) private var appIcon: AppIconStyle = .rose

    var body: some View {
        Form {
            Section {
                Picker("Style", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("appearance.picker")
            } header: {
                Text("Appearance")
            } footer: {
                Text("System follows the appearance set in macOS.")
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
        .accessibilityIdentifier("settings.appearance")
        .onChange(of: appearance) { _, option in
            option.apply()
        }
        .onChange(of: appIcon) { _, style in
            style.apply()
        }
    }
}

private struct AppIconPicker: View {
    @Binding var selection: AppIconStyle

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                ForEach(AppIconStyle.allCases) { style in
                    Button {
                        selection = style
                    } label: {
                        tile(for: style)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(style.title)
                    .accessibilityAddTraits(selection == style ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func tile(for style: AppIconStyle) -> some View {
        if selection == style {
            tileContent(for: style)
                .glassEffect(.regular.tint(.accentColor), in: .rect(cornerRadius: 14))
        } else {
            tileContent(for: style)
        }
    }

    private func tileContent(for style: AppIconStyle) -> some View {
        VStack(spacing: 6) {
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

            Text(style.title)
                .font(.caption)
                .foregroundStyle(selection == style ? .primary : .secondary)
        }
        .contentShape(.rect(cornerRadius: 14))
    }
}
