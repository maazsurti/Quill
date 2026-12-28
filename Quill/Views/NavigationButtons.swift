import SwiftUI

struct NavigationButtons: View {
    let controller: WorkspaceController

    var body: some View {
        HStack(spacing: 2) {
            NavigationButton(controller: controller, direction: .back)
            NavigationButton(controller: controller, direction: .forward)
        }
        .padding(.horizontal, 4)
    }
}

struct NavigationHistoryRow: Identifiable {
    let id: Int
    let entry: NavigationVisit
    let showsFolder: Bool

    var title: String {
        showsFolder ? "\(entry.name) — \(entry.folderName)" : entry.name
    }
}

private struct NavigationButton: View {
    let controller: WorkspaceController
    let direction: NavigationDirection

    @State private var isHolding = false
    @State private var holdTask: Task<Void, Never>?
    @State private var isMenuPresented = false
    @State private var isHovering = false

    private var isEnabled: Bool {
        direction == .back ? controller.canGoBack : controller.canGoForward
    }

    private var title: String {
        direction == .back ? "Go Back" : "Go Forward"
    }

    private var symbol: String {
        direction == .back ? "chevron.left" : "chevron.right"
    }

    private var rows: [NavigationHistoryRow] {
        controller.historyMenuRows(direction)
    }

    var body: some View {
        Button(action: press) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(0.35))
                .frame(width: 24, height: 24)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(isEnabled && isHovering ? 0.1 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .disabled(!isEnabled)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(direction == .back ? "editor.goBack" : "editor.goForward")
        .simultaneousGesture(holdGesture)
        .popover(isPresented: $isMenuPresented, arrowEdge: .bottom) {
            NavigationHistoryMenu(rows: rows, direction: direction) {
                isMenuPresented = false
                controller.jump(to: $0, direction: direction)
            }
        }
        .contextMenu {
            ForEach(rows) { row in
                Button(row.title) {
                    controller.jump(to: row.entry, direction: direction)
                }
            }
        }
    }

    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in startHold() }
            .onEnded { _ in cancelHold() }
    }

    private func press() {
        guard isHolding else {
            move()
            return
        }
        isHolding = false
        holdTask?.cancel()
        holdTask = nil
        isMenuPresented = true
    }

    private func move() {
        switch direction {
        case .back: controller.goBack()
        case .forward: controller.goForward()
        }
    }

    private func startHold() {
        guard !isHolding, isEnabled else { return }
        isHolding = true
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, isHolding else { return }
            isHolding = false
            isMenuPresented = true
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        isHolding = false
    }
}

private struct NavigationHistoryMenu: View {
    let rows: [NavigationHistoryRow]
    let direction: NavigationDirection
    let onSelect: (NavigationVisit) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                Button {
                    onSelect(row.entry)
                } label: {
                    rowLabel(row)
                }
                .buttonStyle(.plain)
                .frame(height: 22)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
        }
        .padding(.vertical, 4)
        .frame(width: 220)
    }

    private func rowLabel(_ row: NavigationHistoryRow) -> some View {
        HStack(spacing: 6) {
            FileIconView(spec: FileIcon.spec(for: row.entry.url, isDirectory: false), size: 11)
            Text(row.entry.name)
                .lineLimit(1)
            if row.showsFolder {
                Text(row.entry.folderName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
