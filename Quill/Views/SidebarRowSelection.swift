import SwiftUI

extension View {
    func sidebarRowSelection(isSelected: Bool, isHovered: Bool = false) -> some View {
        background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.30) : (isHovered ? Color.primary.opacity(0.07) : Color.clear))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
        }
    }
}
