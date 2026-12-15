import SwiftUI

struct NavigatorTabStrip<Tab: Hashable>: View {
    @Binding var selection: Tab
    let tabs: [Tab]
    let title: (Tab) -> String
    let help: (Tab) -> String
    let symbol: (Tab) -> String
    var badge: (Tab) -> Int = { _ in 0 }
    var badgeTint: (Tab) -> Color = { _ in .red }
    let identifier: String
    let itemIdentifier: (Tab) -> String

    @Namespace private var selectedNamespace

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(tabs, id: \.self) { tab in
                        item(for: tab)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: chrome.height(32))
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            select(at: value.location.x, width: proxy.size.width)
                        }
                )
            }
            .frame(height: chrome.height(32))
            .containerShape(Capsule())
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .accessibilityIdentifier(identifier)
    }

    private func item(for tab: Tab) -> some View {
        let isSelected = selection == tab
        let count = badge(tab)
        let accessibilityValue = [count > 0 ? "\(count)" : nil, isSelected ? "Selected" : nil].compactMap { $0 }.joined(separator: ", ")
        return ZStack {
            if isSelected {
                Capsule()
                    .fill(Color.accentColor.opacity(0.22))
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 3)
                    .matchedGeometryEffect(id: "selected", in: selectedNamespace)
            }
            Image(systemName: symbol(tab))
                .font(chrome.font(16, weight: .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(width: chrome.scaled(20), height: chrome.scaled(20))
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(badgeTint(tab)))
                            .fixedSize()
                            .offset(x: 6, y: -4)
                            .accessibilityHidden(true)
                    }
                }
        }
        .frame(maxWidth: .infinity)
        .frame(height: chrome.height(32))
        .contentShape(Rectangle())
        .onTapGesture { selection = tab }
        .help(help(tab))
        .accessibilityElement()
        .accessibilityLabel(title(tab))
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier(itemIdentifier(tab))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func select(at x: CGFloat, width: CGFloat) {
        guard width > 0, !tabs.isEmpty else { return }
        let index = min(tabs.count - 1, max(0, Int(x / width * CGFloat(tabs.count))))
        selection = tabs[index]
    }
}
