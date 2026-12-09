import LanguageServerProtocol
import SwiftUI

struct DocumentItemIcon: View {
    let item: SymbolOutline.Item

    var body: some View {
        JumpBarSymbolBadge(kind: item.kind, name: item.name)
    }
}