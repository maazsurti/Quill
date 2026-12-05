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

    private let iconSize: CGFloat = 56
    private let inset: CGFloat = 4
    private let spacing: CGFloat = 12

    private var boxSize: CGFloat { iconSize + 2 * inset }

    private var iconShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: boxSize * 0.225, style: .continuous)
    }

    var body: some View {
        GlassEffectContainer(spacing: spacing) {
            HStack(spacing: spacing) {
                ForEach(AppIconStyle.allCases) { style in
                    Button {
                        selection = style
                    } label: {
                        tile(for: style)
                    }
                    .buttonStyle(.plain)
                    .contentShape(iconShape)
                    .accessibilityLabel(style.title)
                    .accessibilityAddTraits(selection == style ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func tile(for style: AppIconStyle) -> some View {
        VStack(spacing: 6) {
            icon(for: style)

            Text(style.title)
                .font(.caption)
                .foregroundStyle(selection == style ? .primary : .secondary)
                .frame(width: boxSize)
        }
    }

    @ViewBuilder
    private func icon(for style: AppIconStyle) -> some View {
        Group {
            if selection == style {
                iconContent(for: style)
                    .glassEffect(.regular.tint(.accentColor), in: iconShape)
            } else {
                iconContent(for: style)
            }
        }
        .contentShape(iconShape)
    }

    @ViewBuilder
    private func iconContent(for style: AppIconStyle) -> some View {
        Group {
            if let image = style.image {
                Image(nsImage: image)
                    .resizable()
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .frame(width: iconSize, height: iconSize)
        .padding(inset)
    }
}
