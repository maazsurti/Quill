import LanguageServerProtocol
import SwiftUI

struct DocumentItemIcon: View {
    let item: SymbolOutline.Item

    var body: some View {
        if item.name.hasPrefix("extension ") {
            Text("Ext")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(SymbolOutlineStyle.color(for: item.kind, name: item.name))
        } else {
            Image(systemName: SymbolOutlineStyle.symbolName(for: item.kind))
                .font(.system(size: 13))
                .foregroundStyle(SymbolOutlineStyle.color(for: item.kind, name: item.name))
        }
    }
}

enum SymbolOutlineStyle {
    static func symbolName(for kind: SymbolKind) -> String {
        switch kind {
        case .class: "c.square.fill"
        case .struct: "s.square.fill"
        case .enum, .enumMember: "e.square.fill"
        case .interface: "p.square.fill"
        case .method: "m.square.fill"
        case .function: "f.square.fill"
        case .property, .field: "v.square.fill"
        case .variable: "v.square.fill"
        case .constant: "c.square.fill"
        case .constructor: "m.square.fill"
        case .namespace, .module, .package: "n.square.fill"
        case .typeParameter: "t.square.fill"
        case .key: "k.square.fill"
        default: "questionmark.square.fill"
        }
    }

    static func color(for kind: SymbolKind, name: String) -> SwiftUI.Color {
        if name.hasPrefix("extension ") {
            return SwiftUI.Color(red: 0.55, green: 0.55, blue: 0.60)
        }
        switch kind {
        case .class: return SwiftUI.Color(red: 0.62, green: 0.40, blue: 0.85)
        case .struct: return SwiftUI.Color(red: 0.20, green: 0.72, blue: 0.63)
        case .enum, .enumMember: return SwiftUI.Color(red: 0.78, green: 0.60, blue: 0.22)
        case .interface: return SwiftUI.Color(red: 0.90, green: 0.42, blue: 0.36)
        case .method, .function, .constructor: return SwiftUI.Color(red: 0.52, green: 0.42, blue: 0.86)
        case .property, .field, .variable, .constant: return SwiftUI.Color(red: 0.30, green: 0.58, blue: 0.90)
        case .namespace, .module, .package: return SwiftUI.Color(red: 0.55, green: 0.55, blue: 0.60)
        default: return SwiftUI.Color(red: 0.50, green: 0.50, blue: 0.55)
        }
    }
}
