import SwiftUI

struct IssueFilterBar: View {
    @Binding var filter: IssueFilter
    @FocusState private var isFocused: Bool

    private var hasText: Bool { !filter.text.isEmpty }
    private var isEmphasized: Bool { isFocused || hasText }

    var body: some View {
        Divider()
        HStack(spacing: 5) {
            HStack(spacing: 0) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 12))
                    .foregroundStyle(isEmphasized ? Color.accentColor : Color.secondary)
                    .padding(.leading, 6)

                TextField("Filter", text: $filter.text)
                    .textFieldStyle(.plain)
                    .controlSize(.small)
                    .font(.system(size: 13))
                    .focused($isFocused)
                    .padding(.horizontal, 6)
                    .accessibilityIdentifier("issues.filter.field")

                Button {
                    filter.text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .opacity(hasText ? 1 : 0)
                .disabled(!hasText)
                .help("Clear filter")
                .accessibilityLabel("Clear filter")
                .accessibilityIdentifier("issues.filter.clear")
            }
            .frame(minHeight: 28)
            .background(
                Capsule()
                    .fill(isEmphasized ? Color(nsColor: .textBackgroundColor) : Color.primary.opacity(0.06))
            )
            .overlay(
                Capsule()
                    .stroke(isEmphasized ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.25), lineWidth: 1)
            )
            .onTapGesture { isFocused = true }

            button(
                symbol: "xmark.octagon",
                label: "Show errors only",
                isOn: $filter.showsErrors,
                identifier: "issues.filter.errors"
            )
            button(
                symbol: "exclamationmark.triangle",
                label: "Show warnings only",
                isOn: $filter.showsWarnings,
                identifier: "issues.filter.warnings"
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func button(
        symbol: String,
        label: String,
        isOn: Binding<Bool>,
        identifier: String
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
