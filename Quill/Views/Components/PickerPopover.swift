import SwiftUI

private let pickerPopoverSurface = ConcentricRectangle(corners: .concentric(minimum: 5), isUniform: true)
private let pickerPopoverContainerRadius: CGFloat = 19

protocol PickerPopoverRow: Identifiable where ID == String {
    var title: String { get }
    var section: String? { get }
    var isSelected: Bool { get }
    var isAction: Bool { get }
    var icon: AnyView? { get }
    var identifier: String? { get }
    func choose()
}

struct PickerPopoverItem: PickerPopoverRow {
    let id: String
    let title: String
    var section: String? = nil
    var isSelected = false
    var isAction = false
    var icon: AnyView? = nil
    var identifier: String? = nil
    let action: () -> Void

    func choose() {
        action()
    }
}

struct PickerPopover<Row: PickerPopoverRow>: View {
    let items: [Row]
    let actions: [Row]
    let initialSelection: String?
    var emptyMessage: String? = nil
    @Binding var isPresented: Bool

    @State private var filter = ""
    @State private var highlighted: String?
    @FocusState private var filterFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
                TextField("Filter", text: $filter)
                    .textFieldStyle(.plain)
                    .focused($filterFocused)
                    .onKeyPress { handle($0) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary, in: pickerPopoverSurface)

            Divider()
                .padding(.vertical, 6)

            ScrollView {
                LazyVStack(spacing: 1) {
                    if matchingItems.isEmpty {
                        if let emptyMessage {
                            messageRow(emptyMessage)
                        }
                    } else {
                        ForEach(sectionOrder, id: \.self) { section in
                            if let section {
                                sectionHeader(section)
                            }
                            ForEach(rows(in: section)) { row in
                                itemRow(row)
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
            }
            .frame(minHeight: 60, maxHeight: 320)
            .containerShape(.rect(cornerRadius: pickerPopoverContainerRadius))

            Divider()
                .padding(.vertical, 6)

            VStack(spacing: 1) {
                ForEach(actions) { row in
                    actionRow(row)
                }
            }
            .padding(.horizontal, 6)
            .containerShape(.rect(cornerRadius: pickerPopoverContainerRadius))
        }
        .frame(width: 260)
        .padding(6)
        .containerShape(.rect(cornerRadius: pickerPopoverContainerRadius))
        .onAppear {
            filter = ""
            highlighted = initialSelection
            filterFocused = true
        }
        .onChange(of: filter) { _, _ in
            if let highlighted, !navigable.contains(where: { $0.id == highlighted }) {
                self.highlighted = matchingItems.first?.id
            }
        }
        .onKeyPress { handle($0) }
    }

    private var needle: String {
        filter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchingItems: [Row] {
        guard !needle.isEmpty else { return items }
        return items.filter { $0.title.localizedCaseInsensitiveContains(needle) }
    }

    private var sectionOrder: [String?] {
        var result: [String?] = []
        for item in matchingItems where !result.contains(item.section) {
            result.append(item.section)
        }
        return result
    }

    private var navigable: [Row] {
        matchingItems + actions
    }

    private func rows(in section: String?) -> [Row] {
        matchingItems.filter { $0.section == section }
    }

    @ViewBuilder
    private func rowContent(_ row: Row) -> some View {
        HStack(spacing: 6) {
            if row.isSelected {
                Image(systemName: "checkmark")
                    .frame(width: 12)
            } else if !row.isAction {
                Color.clear.frame(width: 12)
            }
            if let icon = row.icon {
                icon.foregroundStyle(highlighted == row.id ? .white : .secondary)
            }
            Text(row.title)
                .lineLimit(1)
                .foregroundStyle(highlighted == row.id ? .white : .primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(highlighted == row.id ? Color.accentColor : Color.clear, in: pickerPopoverSurface)
        .contentShape(pickerPopoverSurface)
        .accessibilityIdentifier(row.identifier ?? row.id)
    }

    private func itemRow(_ row: Row) -> some View {
        rowContent(row)
            .onHover { hovering in
                if hovering { highlighted = row.id }
            }
            .onTapGesture { row.choose() }
    }

    private func actionRow(_ row: Row) -> some View {
        rowContent(row)
            .onHover { hovering in
                if hovering { highlighted = row.id }
            }
            .onTapGesture {
                isPresented = false
                row.choose()
            }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .accessibilityHidden(true)
    }

    private func messageRow(_ message: String) -> some View {
        Text(message)
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .accessibilityIdentifier("picker.empty")
    }

    private func handle(_ key: KeyPress) -> KeyPress.Result {
        switch key.key {
        case .escape:
            isPresented = false
            return .handled
        case .return:
            guard let highlighted,
                  let row = navigable.first(where: { $0.id == highlighted })
            else { return .handled }
            if row.isAction { isPresented = false }
            row.choose()
            return .handled
        case .upArrow, .downArrow:
            let list = navigable
            guard !list.isEmpty else { return .handled }
            let current = highlighted.flatMap { id in list.firstIndex { $0.id == id } } ?? -1
            let next: Int
            if key.key == .upArrow {
                next = current <= 0 ? list.count - 1 : current - 1
            } else {
                next = current + 1 >= list.count ? 0 : current + 1
            }
            highlighted = list[next].id
            return .handled
        default:
            return .ignored
        }
    }
}
