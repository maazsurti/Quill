import SwiftUI

struct AppearanceSettingsView: View {
    @AppStorage(AppIconStyle.storageKey) private var appIcon: AppIconStyle = .rose

    var body: some View {
        Form {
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
