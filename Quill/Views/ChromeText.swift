import SwiftUI

struct ChromeText: Equatable {
    static let storageKey = "chromeFontSize"
    static let minimum = 11.0
    static let maximum = 18.0
    static let step = 1.0
    static let defaultSize = 13.0

    let fontSize: CGFloat

    init(fontSize: CGFloat) {
        self.fontSize = fontSize
    }

    static func clamp(_ size: Double) -> Double {
        min(max(size, minimum), maximum)
    }

    var scale: CGFloat {
        fontSize / CGFloat(Self.defaultSize)
    }

    func scaled(_ size: CGFloat) -> CGFloat {
        (size * scale).rounded()
    }

    func height(_ size: CGFloat) -> CGFloat {
        scaled(size)
    }

    func font(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: size * scale, weight: weight, design: design)
    }
}
