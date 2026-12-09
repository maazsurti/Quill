import SwiftUI

struct NavigatorTabStrip<Tab: Hashable>: View {
    @Binding var selection: Tab
    let tabs: [Tab]
    let title: (Tab) -> String
    let help: (Tab) -> String
    let symbol: (Tab) -> String
    var badge: (Tab) -> Int = { _ in 0 }
    let identifier: String
    let itemIdentifier: (Tab) -> String

    @Namespace private var selectedNamespace

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(tabs, id: \.self) { tab in
                        item(for: tab)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 28)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            select(at: value.location.x, width: proxy.size.width)
                        }
                )
            }
            .frame(height: 28)
            .containerShape(Capsule())
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .accessibilityIdentifier(identifier)
    }

    private func item(for tab: Tab) -> some View {
        let isSelected = selection == tab
        let count = badge(tab)
        return ZStack {
            if isSelected {
                Capsule()
                    .fill(Color.accentColor.opacity(0.22))
                    .padding(.horizontal, 3)
                    .padding(.vertical, 3)
                    .matchedGeometryEffect(id: "selected", in: selectedNamespace)
            }
            Image(systemName: symbol(tab))
                .font(.system(size: 16, weight: .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 28)
        .overlay(alignment: .topTrailing) {
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.red))
                    .offset(x: -4, y: -2)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { selection = tab }
        .help(help(tab))
        .accessibilityElement()
        .accessibilityLabel(title(tab))
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityIdentifier(itemIdentifier(tab))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func select(at x: CGFloat, width: CGFloat) {
        guard width > 0, !tabs.isEmpty else { return }
        let index = min(tabs.count - 1, max(0, Int(x / width * CGFloat(tabs.count))))
        selection = tabs[index]
    }
}
