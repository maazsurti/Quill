import AppKit
import SwiftTerm

final class TerminalDisplay: LocalProcessTerminalView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        applyTheme()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsChanged),
            name: UserDefaults.didChangeNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        applyTheme()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc nonisolated private func settingsChanged() {
        Task { @MainActor [weak self] in
            self?.applyFont()
        }
    }

    private func applyFont() {
        let desired = NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
        guard font.fontName != desired.fontName || font.pointSize != desired.pointSize else { return }
        font = desired
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }

    private static var fontSize: CGFloat {
        let stored = UserDefaults.standard.double(forKey: "terminalFontSize")
        let size = stored == 0 ? 11 : stored
        return CGFloat(EditorFontSize.clamp(size))
    }

    private var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func applyTheme() {
        font = .monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
        configureNativeColors()
        selectedTextBackgroundColor = NSColor.selectedContentBackgroundColor
        caretColor = NSColor.textColor
        installColors(Self.palette(dark: isDarkAppearance))
    }

    private static func palette(dark: Bool) -> [Color] {
        let values: [UInt32] = dark
            ? [0x2E34_36, 0xEF29_29, 0x8AE2_34, 0xFCE9_4F, 0x729F_CF, 0xAD7F_A8, 0x34E2_E2, 0xEEEE_EC,
               0x5557_53, 0xFF6B_6B, 0xB6F0_6B, 0xFFF3_8F, 0x9CC2_EF, 0xD3A6_CF, 0x6BF0_F0, 0xFFFF_FF]
            : [0x2429_2E, 0xC039_2B, 0x1A7F_37, 0x8A6D_00, 0x1E5A_B4, 0x8A3F_8A, 0x0F7A_7F, 0x5A62_6B,
               0x6B72_7A, 0xD03A_2A, 0x1E8C_3E, 0x9A7A_00, 0x2468_C8, 0x9A4A_9A, 0x128A_8F, 0x3A41_4A]
        return values.map { packed in
            Color(
                red: UInt16((packed >> 16) & 0xFF) * 257,
                green: UInt16((packed >> 8) & 0xFF) * 257,
                blue: UInt16(packed & 0xFF) * 257
            )
        }
    }
}
