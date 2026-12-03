import AppKit
import SwiftUI

struct ShortcutRecorder: View {
    let action: ShortcutAction
    let store: ShortcutStore

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var conflictAction: ShortcutAction?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            controls

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 240, alignment: .trailing)
            }
        }
        .onChange(of: store.revision) {
            message = nil
        }
        .alert(
            conflictTitle,
            isPresented: Binding(
                get: { conflictAction != nil },
                set: { if !$0 { conflictAction = nil } }
            ),
            presenting: conflictAction
        ) { other in
            Button("Swap") {
                store.swap(action, with: other)
                conflictAction = nil
            }
            Button("Cancel", role: .cancel) {
                conflictAction = nil
            }
        } message: { other in
            Text("\(other.title) already uses these keys. Swapping gives \(other.title) the shortcut \(action.title) has now.")
        }
        .onDisappear {
            stopRecording()
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Button {
                toggleRecording()
            } label: {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(isRecording ? .secondary : .primary)
                    .frame(minWidth: 76)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.primary.opacity(isRecording ? 0.06 : 0.09))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(isRecording ? Color.accentColor : Color.clear)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .help(message ?? "Click, then press the keys you want.")

            if store.isCustomized(action) {
                Button {
                    store.reset(action)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .help("Reset to the default shortcut")
                .accessibilityLabel("Reset \(action.title) to the default shortcut")
            }
        }
    }

    private var label: String {
        if isRecording { return "Press keys" }
        if let combo = store.combo(for: action) { return combo.glyphs }
        return "None"
    }

    private var accessibilityLabel: String {
        if isRecording { return "Recording a new shortcut for \(action.title)" }
        if let combo = store.combo(for: action) { return "\(action.title): \(combo.glyphs)" }
        return "\(action.title): no shortcut"
    }

    private var conflictTitle: String {
        guard let other = conflictAction else { return "Shortcut in Use" }
        return "\(other.title) is already using this shortcut"
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        guard monitor == nil else { return }
        message = nil
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        isRecording = false
    }

    private func handle(_ event: NSEvent) {
        message = nil
        if event.keyCode == 53 {
            stopRecording()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            store.clear(action)
            stopRecording()
            return
        }
        guard let combo = ShortcutCombo(event: event) else { return }
        switch store.rejection(for: combo, action: action) {
        case nil:
            store.assign(combo, to: action)
            stopRecording()
        case .conflict(let other):
            stopRecording()
            conflictAction = other
        case .needsModifier:
            message = "Add Command or Control to the keys."
            NSSound.beep()
        case .unsupported:
            message = "That key can't be used as a shortcut."
            NSSound.beep()
        case .reserved:
            message = "macOS already uses those keys."
            NSSound.beep()
        }
    }
}
