import SwiftUI

extension View {
    func sidebarRowSelection(isSelected: Bool, isHovered: Bool = false) -> some View {
        modifier(SidebarRowSelectionModifier(isSelected: isSelected, isHovered: isHovered))
    }
}

private struct SidebarRowSelectionModifier: ViewModifier {
    let isSelected: Bool
    let isHovered: Bool

    @Environment(\.controlActiveState) private var controlActiveState

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(fill)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 1)
            }
    }

    private var fill: Color {
        if isSelected {
            return Color(nsColor: controlActiveState == .key ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor)
        }
        return isHovered ? Color.primary.opacity(0.07) : Color.clear
    }
}
