import SwiftUI

struct CapsuleSegmentedPicker<Value: Hashable & Identifiable>: View {
    let label: String
    let options: [Value]
    let title: KeyPath<Value, String>
    let identifier: String
    @Binding var selection: Value

    @Namespace private var thumb
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                Button {
                    select(option)
                } label: {
                    Text(option[keyPath: title])
                        .font(chrome.font(12, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: chrome.height(24))
                        .foregroundStyle(isSelected(option) ? Color.primary : Color.secondary)
                        .background {
                            if isSelected(option) {
                                Capsule()
                                    .fill(thumbFill)
                                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contentShape(Capsule())
                .accessibilityLabel(option[keyPath: title])
                .accessibilityAddTraits(isSelected(option) ? [.isSelected] : [])
                .accessibilityIdentifier("\(identifier).\(option.id)")
            }
        }
        .padding(2)
        .background(Capsule().fill(trackFill))
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        }
        .frame(height: chrome.height(28))
        .focusable()
        .focused($isFocused)
        .onKeyPress(.leftArrow) { move(by: -1); return .handled }
        .onKeyPress(.rightArrow) { move(by: 1); return .handled }
        .onKeyPress(.upArrow) { move(by: -1); return .handled }
        .onKeyPress(.downArrow) { move(by: 1); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue(selection[keyPath: title])
        .accessibilityIdentifier(identifier)
    }

    private var trackFill: Color {
        Color.black.opacity(colorScheme == .dark ? 0.24 : 0.06)
    }

    private var thumbFill: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.1)
    }

    private func isSelected(_ option: Value) -> Bool {
        option.id == selection.id
    }

    private func select(_ option: Value) {
        isFocused = true
        withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3)) {
            selection = option
        }
    }

    private func move(by offset: Int) {
        guard let index = options.firstIndex(where: { $0.id == selection.id }) else { return }
        select(options[min(max(index + offset, 0), options.count - 1)])
    }
}
