import SwiftUI

struct IssueFilterBar: View {
    @Binding var filter: IssueFilter
    @FocusState private var isFocused: Bool

    private var hasText: Bool { !filter.text.isEmpty }
    private var isEmphasized: Bool { isFocused || hasText }

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 4) {
                HStack(spacing: 2) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 12))
                        .foregroundStyle(isEmphasized ? Color.accentColor : Color.secondary)
                        .padding(.leading, 4)

                    TextField("Filter", text: $filter.text)
                        .textFieldStyle(.plain)
                        .controlSize(.small)
                        .font(.system(size: 13))
                        .focused($isFocused)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("issues.filter.field")

                    Button {
                        filter.text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .opacity(hasText ? 1 : 0)
                    .disabled(!hasText)
                    .help("Clear filter")
                    .accessibilityLabel("Clear filter")
                    .accessibilityIdentifier("issues.filter.clear")
                }
                .frame(minHeight: 26)
                .padding(.trailing, 6)
                .glassEffect(.regular, in: .capsule)
                .onTapGesture { isFocused = true }

                Button {
                    filter.recentOnly.toggle()
                } label: {
                    Image(systemName: "clock")
                        .font(.system(size: 12))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.mini)
                .foregroundStyle(filter.recentOnly ? Color.accentColor : Color.secondary)
                .help("Show recent issues only")
                .accessibilityLabel("Show recent issues only")
                .accessibilityAddTraits(filter.recentOnly ? .isSelected : [])
                .accessibilityIdentifier("issues.filter.recent")

                Button {
                    filter.showsErrors.toggle()
                } label: {
                    Image(systemName: "exclamationmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.mini)
                .foregroundStyle(filter.showsErrors ? Color.accentColor : Color.secondary)
                .help("Show errors only")
                .accessibilityLabel("Show errors only")
                .accessibilityAddTraits(filter.showsErrors ? .isSelected : [])
                .accessibilityIdentifier("issues.filter.errors")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
    }
}
