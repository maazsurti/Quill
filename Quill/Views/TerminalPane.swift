import AppKit
import SwiftUI

struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let terminal = session.view
        terminal.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(terminal)
        NSLayoutConstraint.activate([
            terminal.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            terminal.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            terminal.topAnchor.constraint(equalTo: container.topAnchor),
            terminal.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        session.focusIfNeeded()
    }
}

struct TerminalPane: View {
    let session: TerminalSession

    var body: some View {
        ZStack {
            TerminalHost(session: session)
                .padding(8)

            if session.hasExited {
                VStack(spacing: 10) {
                    Text(exitMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .layoutMetric("terminal.message")

                    Button("Restart") {
                        session.restart()
                    }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("quill.terminal.restart")
                    .layoutMetric("terminal.restart")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(.separator)
                }
            }
        }
        .onAppear {
            session.requestFocus()
            session.focusIfNeeded()
        }
    }

    private var exitMessage: String {
        if let code = session.exitCode {
            return "The shell exited with status \(code)."
        }
        return "The shell exited."
    }
}

struct BottomPane: View {
    @Bindable var controller: WorkspaceController
    @State private var filter: ConsoleView.Filter = .all
    @State private var autoScroll = true

    var body: some View {
        VStack(spacing: 0) {
            header
            switch controller.bottomTab {
            case .console:
                ConsoleView(controller: controller, filter: $filter, autoScroll: $autoScroll)
                    .accessibilityIdentifier("quill.console.view")
            case .terminal:
                TerminalPane(session: controller.terminalSession)
                    .accessibilityIdentifier("quill.terminal.pane")
            }
        }
        .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                tabButton(.console)
                tabButton(.terminal)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("quill.bottom.switcher")

            if controller.bottomTab == .console {
                Divider()
                    .frame(height: 12)

                HStack(spacing: 2) {
                    ForEach(ConsoleView.Filter.allCases) { value in
                        filterButton(value)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("quill.console.filter")

                Spacer()

                Toggle(isOn: $autoScroll) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 11))
                }
                .toggleStyle(.button)
                .buttonStyle(.borderless)
                .help("Keep the newest line in view")
                .accessibilityLabel("Keep the newest line in view")

                Button {
                    controller.logLines.removeAll()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("Clear the console")
                .accessibilityLabel("Clear the console")
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(BottomHeaderBackground())
    }

    private func tabButton(_ tab: WorkspaceController.BottomTab) -> some View {
        Button {
            controller.bottomTab = tab
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 10, weight: .medium))
                Text(tab.title)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 7)
            .frame(height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(BottomHeaderButtonStyle(isActive: controller.bottomTab == tab))
        .help(tab.help)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(controller.bottomTab == tab ? [.isButton, .isSelected] : .isButton)
    }

    private func filterButton(_ value: ConsoleView.Filter) -> some View {
        Button {
            filter = value
        } label: {
            Text(value.rawValue)
                .font(.system(size: 11))
                .padding(.horizontal, 7)
                .frame(height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(BottomHeaderButtonStyle(isActive: filter == value))
        .accessibilityLabel(value.rawValue)
        .accessibilityAddTraits(filter == value ? [.isButton, .isSelected] : .isButton)
    }
}

struct BottomHeaderButtonStyle: ButtonStyle {
    let isActive: Bool
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.primary.opacity(fillOpacity(configuration)))
            )
            .onHover { isHovering = $0 }
    }

    private func fillOpacity(_ configuration: Configuration) -> Double {
        if configuration.isPressed { return 0.14 }
        if isActive { return 0.09 }
        return isHovering ? 0.05 : 0
    }
}

struct BottomHeaderBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.03))
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(height: 1)
            }
    }
}

extension WorkspaceController.BottomTab {
    var symbol: String {
        switch self {
        case .console: "text.alignleft"
        case .terminal: "terminal"
        }
    }

    var help: String {
        switch self {
        case .console: "Show build and app output"
        case .terminal: "Show terminal"
        }
    }
}
