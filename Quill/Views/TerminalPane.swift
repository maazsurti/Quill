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
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("quill.terminal.restart")
                    .layoutMetric("terminal.restart")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .glassEffect(.regular, in: .rect(cornerRadius: 10))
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
            GlassEffectContainer(spacing: 2) {
                HStack(spacing: 2) {
                    ForEach(WorkspaceController.BottomTab.allCases, id: \.self) { tab in
                        panelButton(
                            title: tab.title,
                            symbol: tab.symbol,
                            help: tab.help,
                            isSelected: controller.bottomTab == tab
                        ) {
                            controller.bottomTab = tab
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("quill.bottom.switcher")

            if controller.bottomTab == .console {
                Divider()
                    .frame(height: 14)

                GlassEffectContainer(spacing: 2) {
                    HStack(spacing: 2) {
                        ForEach(ConsoleView.Filter.allCases) { value in
                            panelButton(
                                title: value.rawValue,
                                symbol: value.symbol,
                                help: value.help,
                                isSelected: filter == value
                            ) {
                                filter = value
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("quill.console.filter")

                Spacer(minLength: 8)

                ConsoleAutoScrollToggle(autoScroll: $autoScroll)

                Button {
                    controller.logLines.removeAll()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Clear the console")
                .accessibilityLabel("Clear the console")
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
    }

    private func panelButton(
        title: String,
        symbol: String,
        help: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(.system(size: 11))
                .padding(.horizontal, 7)
                .frame(height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        .glassEffect(
            isSelected ? .regular.interactive() : .identity,
            in: .rect(cornerRadius: 6)
        )
        .help(help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct ConsoleAutoScrollToggle: View {
    @Binding var autoScroll: Bool

    var body: some View {
        Toggle(isOn: $autoScroll) {
            Image(systemName: "text.line.last.and.arrowtriangle.forward")
                .foregroundStyle(autoScroll ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        }
        .toggleStyle(.button)
        .buttonStyle(.borderless)
        .help("Keep the newest line in view")
        .accessibilityLabel("Keep the newest line in view")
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
