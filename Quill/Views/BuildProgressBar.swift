import SwiftUI

struct BuildProgressBar: View {
    let progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let cornerInset: CGFloat = 11

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.accentColor.opacity(0.15))
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: proxy.size.width * min(max(progress, 0), 1))
                    .animation(reduceMotion ? nil : .linear(duration: 0.15), value: progress)
            }
        }
        .frame(height: 2)
    }
}
