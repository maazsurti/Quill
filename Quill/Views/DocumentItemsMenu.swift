import LanguageServerProtocol
import SwiftUI

private let documentItemsWidth: CGFloat = 320
private let documentItemsRowHeight: CGFloat = 24
private let documentItemsHeaderHeight: CGFloat = 22
private let documentItemsListLimit: CGFloat = 400
private let documentItemsInset: CGFloat = 6
private let documentItemsIndent: CGFloat = 14
private let documentItemsCorner: CGFloat = 12

struct DocumentItemsButton: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        Button {
            controller.showDocumentItems()
        } label: {
            Image(systemName: "list.bullet.indent")
                .font(.system(size: 13, weight: .medium))
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .frame(width: 30, height: 30)
        .help("Show Document Items (⌃6)")
        .accessibilityLabel("Show Document Items")
        .accessibilityIdentifier("editor.documentItems")
        .accessibilityValue(documentItemsState)
    }

    private var documentItemsState: String {
        switch controller.symbolOutline.state {
        case .idle: "Idle"
        case .loading: "Loading Symbols"
        case .loaded: "\(controller.symbolOutline.items.count) Symbols"
        }
    }
}

struct DocumentItemsMenu: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(documentItemsInset)
        .frame(width: documentItemsWidth)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: documentItemsCorner, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.documentItemsMenu")
    }

    @ViewBuilder
    private var content: some View {
        let items = controller.symbolOutline.items
        if items.isEmpty {
            switch controller.symbolOutline.state {
            case .idle, .loading:
                message("Loading Symbols…", systemImage: "clock", identifier: "documentItems.loading")
            case .loaded:
                message("No Symbols", systemImage: "circle.slash", identifier: "documentItems.empty")
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if item.isMark {
                            sectionHeader(item, index: index)
                        } else {
                            DocumentItemRow(item: item, index: index) {
                                controller.chooseDocumentItem(item)
                            }
                        }
                    }
                }
            }
            .frame(height: listHeight(items))
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func listHeight(_ items: [SymbolOutline.Item]) -> CGFloat {
        let rows = items.count
        let height = CGFloat(rows) * documentItemsRowHeight
            + CGFloat(max(0, rows - 1))
            + CGFloat(items.count(where: \.isMark)) * documentItemsHeaderHeight
        return min(height, documentItemsListLimit)
    }

    private func message(_ text: String, systemImage: String, identifier: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: documentItemsRowHeight)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(text)
    }

    private func sectionHeader(_ item: SymbolOutline.Item, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if index > 0 {
                Divider()
                    .padding(.vertical, 3)
            }
            Text(item.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.leading, CGFloat(item.level) * documentItemsIndent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: documentItemsHeaderHeight)
                .accessibilityIdentifier("documentItems.mark.\(index)")
        }
    }
}

private struct DocumentItemRow: View {
    let item: SymbolOutline.Item
    let index: Int
    let choose: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 6) {
                DocumentItemIcon(item: item)
                    .frame(width: 16, height: 16)
                Text(item.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: documentItemsRowHeight)
            .background(
                isHovering ? Color.accentColor.opacity(0.16) : Color.clear,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, CGFloat(item.level) * documentItemsIndent)
        .onHover { isHovering = $0 }
        .accessibilityIdentifier("documentItems.row.\(item.level).\(index)")
        .accessibilityLabel(item.name)
    }
}

private struct DocumentItemIcon: View {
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
