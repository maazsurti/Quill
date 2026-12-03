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

    var body: some View {
        VStack(spacing: 0) {
            switcher
            Divider()
            switch controller.bottomTab {
            case .console:
                ConsoleView(controller: controller)
                    .accessibilityIdentifier("quill.console.view")
            case .terminal:
                TerminalPane(session: controller.terminalSession)
                    .accessibilityIdentifier("quill.terminal.pane")
            }
        }
        .background(.background)
    }

    private var switcher: some View {
        HStack(spacing: 8) {
            Picker("Bottom Area", selection: $controller.bottomTab) {
                ForEach(WorkspaceController.BottomTab.allCases, id: \.self) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("quill.bottom.switcher")

            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
    }
}
