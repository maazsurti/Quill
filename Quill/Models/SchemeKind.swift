import Foundation

public enum SchemeKind {
    public static func symbol(for schemeName: String) -> String {
        let name = schemeName.lowercased()
        if name.hasSuffix("uitests") || name.hasSuffix("tests") {
            return "checkmark.diamond"
        }
        if name.contains("widget") {
            return "widget.small"
        }
        if name.hasSuffix("extension") || name.hasSuffix("intents") || name.hasSuffix("intentsui") || name.hasSuffix("clip") {
            return "puzzlepiece.extension"
        }
        if name.hasSuffix("kit") || name.hasSuffix("framework") {
            return "shippingbox"
        }
        return "app"
    }
}
