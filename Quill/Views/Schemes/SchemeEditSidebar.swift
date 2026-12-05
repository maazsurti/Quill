import SwiftUI

enum SchemeEditPane: String, CaseIterable, Identifiable {
    case build = "Build"
    case run = "Run"
    case test = "Test"
    case profile = "Profile"
    case analyze = "Analyze"
    case archive = "Archive"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .build: "hammer"
        case .run: "play"
        case .test: "diamond"
        case .profile: "waveform.path.ecg"
        case .analyze: "gauge"
        case .archive: "archivebox"
        }
    }

    func subtitle(for draft: SchemeDraft) -> String {
        switch self {
        case .build: "\(draft.targets.count) targets"
        case .run: draft.runConfiguration
        case .test: draft.testConfiguration
        case .profile: draft.profileConfiguration
        case .analyze: draft.analyzeConfiguration
        case .archive: draft.archiveConfiguration
        }
    }
}

struct SchemeEditSidebar: View {
    @Binding var selection: SchemeEditPane
    let draft: SchemeDraft

    var body: some View {
        VStack(spacing: 2) {
            ForEach(SchemeEditPane.allCases) { pane in
                HStack(spacing: 8) {
                    ZStack {
                        Image(systemName: pane.symbol)
                            .font(.system(size: 14))
                        if pane == .test {
                            Image(systemName: "play")
                                .font(.system(size: 6, weight: .bold))
                                .offset(y: 0.5)
                        }
                    }
                    .frame(width: 16)
                    .foregroundStyle(Color.accentColor)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(pane.rawValue)
                            .font(.system(size: 12, weight: .medium))
                        Text(pane.subtitle(for: draft))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    selection == pane ? Color.accentColor.opacity(0.18) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5))
                .onTapGesture { selection = pane }
                .accessibilityLabel(pane.rawValue)
                .accessibilityValue(pane.subtitle(for: draft))
            }
            Spacer(minLength: 0)
        }
        .frame(width: 190)
    }
}