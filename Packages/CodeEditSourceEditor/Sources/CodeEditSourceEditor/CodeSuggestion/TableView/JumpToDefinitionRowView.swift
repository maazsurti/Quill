import AppKit
import SwiftUI

@available(macOS 26.0, *)
struct JumpToDefinitionRowContent: View {
    let link: JumpToDefinitionLink
    let selected: Bool
    let hovered: Bool
    let showsDivider: Bool

    var body: some View {
        HStack(spacing: 8) {
            link.image
                .font(.system(size: 12))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(width: 20, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(link.label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let detail = link.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(height: 44)
        .background {
            if selected || hovered {
                ConcentricRectangle()
                    .fill(
                        selected
                            ? Color.accentColor.opacity(0.18)
                            : Color(nsColor: .labelColor).opacity(0.06)
                    )
                    .padding(4)
            }
        }
        .containerShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(height: 1)
                    .padding(.horizontal, 8)
            }
        }
    }
}

@available(macOS 26.0, *)
final class JumpToDefinitionRowView: NSTableRowView {
    private let hosting: NSHostingView<AnyView>
    private var link: JumpToDefinitionLink?
    private var showsDivider = false
    private var tracking: NSTrackingArea?
    var isHovered = false {
        didSet { updateContent() }
    }
    private var hovered = false

    init(link: JumpToDefinitionLink, showsDivider: Bool) {
        self.link = link
        self.showsDivider = showsDivider
        hosting = NSHostingView(rootView: AnyView(EmptyView()))
        super.init(frame: .zero)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: topAnchor),
            hosting.bottomAnchor.constraint(equalTo: bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        updateContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isSelected: Bool {
        didSet { updateContent() }
    }

    override func drawSelection(in dirtyRect: NSRect) {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    private func setHovered(_ value: Bool) {
        hovered = value
        updateContent()
    }

    private func updateContent() {
        guard let link else { return }
        hosting.rootView = AnyView(
            JumpToDefinitionRowContent(
                link: link,
                selected: isSelected,
                hovered: hovered,
                showsDivider: showsDivider
            )
        )
    }
}
