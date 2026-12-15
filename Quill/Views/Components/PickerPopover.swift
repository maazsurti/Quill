import SwiftUI

private let pickerPopoverRadius: CGFloat = 19
private let pickerPopoverInset: CGFloat = 8
private let pickerPopoverSurface = RoundedRectangle(
    cornerRadius: pickerPopoverRadius - pickerPopoverInset,
    style: .continuous
)
private let pickerPopoverRowHeight: CGFloat = 24
private let pickerPopoverRowSpacing: CGFloat = 1
private let pickerPopoverHeaderHeight: CGFloat = 22
private let pickerPopoverRowInset: CGFloat = 9
private let pickerPopoverListLimit: CGFloat = 320

protocol PickerPopoverRow: Identifiable where ID == String {
    var title: String { get }
    var section: String? { get }
    var isSelected: Bool { get }
    var isAction: Bool { get }
    var isRecent: Bool { get }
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
    var isRecent = false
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
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @State private var filter = ""
    @State private var highlighted: String?
    @FocusState private var filterFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            filterField

            Divider()
                .padding(.horizontal, pickerPopoverRowInset)
                .padding(.vertical, 6)

            ScrollView {
                LazyVStack(spacing: pickerPopoverRowSpacing) {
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
            }
            .frame(height: listHeight)
            .scrollBounceBehavior(.basedOnSize)

            Divider()
                .padding(.horizontal, pickerPopoverRowInset)
                .padding(.vertical, 6)

            VStack(spacing: pickerPopoverRowSpacing) {
                ForEach(actions) { row in
                    actionRow(row)
                }
            }
        }
        .frame(width: chrome.scaled(260))
        .padding(pickerPopoverInset)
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

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(chrome.font(12, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Filter", text: $filter)
                .textFieldStyle(.plain)
                .font(chrome.font(13))
                .focused($filterFocused)
                .onKeyPress { handle($0) }
        }
        .padding(.horizontal, pickerPopoverRowInset)
        .frame(height: chrome.height(pickerPopoverRowHeight + 4))
        .background(Color.primary.opacity(0.07), in: pickerPopoverSurface)
    }

    private var listHeight: CGFloat {
        let rowCount = matchingItems.isEmpty ? (emptyMessage == nil ? 0 : 1) : matchingItems.count
        let headerCount = matchingItems.isEmpty ? 0 : sectionOrder.compactMap { $0 }.count
        let children = rowCount + headerCount
        guard children > 0 else { return 0 }
        let height = CGFloat(rowCount) * chrome.height(pickerPopoverRowHeight)
            + CGFloat(headerCount) * chrome.height(pickerPopoverHeaderHeight)
            + CGFloat(children - 1) * pickerPopoverRowSpacing
        return min(height, chrome.scaled(pickerPopoverListLimit))
    }
    private var needle: String {
        filter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchingItems: [Row] {
        guard !needle.isEmpty else { return items }
        return items.filter { !$0.isRecent && $0.title.localizedCaseInsensitiveContains(needle) }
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
        .padding(.horizontal, pickerPopoverRowInset)
        .font(chrome.font(13))
        .frame(height: chrome.height(pickerPopoverRowHeight))
        .background(highlighted == row.id ? Color.accentColor : Color.clear, in: pickerPopoverSurface)
        .contentShape(pickerPopoverSurface)
        .accessibilityIdentifier(row.identifier ?? row.id)
        .accessibilityLabel(row.title)
        .accessibilityAddTraits(.isButton)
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
            .font(chrome.font(11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, pickerPopoverRowInset)
            .padding(.bottom, 3)
            .frame(maxWidth: .infinity, minHeight: chrome.height(pickerPopoverHeaderHeight), maxHeight: chrome.height(pickerPopoverHeaderHeight), alignment: .bottomLeading)
            .accessibilityHidden(true)
    }

    private func messageRow(_ message: String) -> some View {
        Text(message)
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, pickerPopoverRowInset)
            .frame(height: chrome.height(pickerPopoverRowHeight))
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
