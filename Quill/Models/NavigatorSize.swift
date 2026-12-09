import CoreGraphics

struct NavigatorSize: Equatable {
    static let storageKey = "sidebarFontSize"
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

    var headerFontSize: CGFloat { max(10, fontSize - 2) }

    var iconSize: CGFloat { fontSize + 3 }

    var rowHeight: CGFloat { max(22, (fontSize * 1.7).rounded()) }
}
