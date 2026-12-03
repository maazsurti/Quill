import AppKit

@MainActor
enum AboutPanel {
    static func show() {
        let names = ThirdPartyNotices.projects.map(\.name).joined(separator: ", ")
        let credits = NSMutableAttributedString(string: "Includes open-source software: ", attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor
        ])
        credits.append(NSAttributedString(string: names, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor
        ]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        credits.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            .applicationName: "Quill"
        ])
    }
}
