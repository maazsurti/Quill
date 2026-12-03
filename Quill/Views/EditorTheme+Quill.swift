import AppKit
import CodeEditSourceEditor

enum EditorAppearance {
    case light
    case dark
}

extension EditorTheme {
    static func quill(for appearance: EditorAppearance) -> EditorTheme {
        switch appearance {
        case .light:
            return EditorTheme(
                text: .init(color: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)),
                insertionPoint: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
                invisibles: .init(color: NSColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1)),
                background: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                lineHighlight: NSColor(srgbRed: 0.949, green: 0.969, blue: 0.992, alpha: 1),
                selection: NSColor(srgbRed: 0.706, green: 0.843, blue: 1, alpha: 1),
                keywords: .init(
                    color: NSColor(srgbRed: 0.678, green: 0.239, blue: 0.643, alpha: 1),
                    weight: .semibold
                ),
                commands: .init(color: NSColor(srgbRed: 0.471, green: 0.286, blue: 0.165, alpha: 1)),
                types: .init(color: NSColor(srgbRed: 0.043, green: 0.31, blue: 0.475, alpha: 1)),
                attributes: .init(color: NSColor(srgbRed: 0.514, green: 0.424, blue: 0.157, alpha: 1)),
                variables: .init(color: NSColor(srgbRed: 0.059, green: 0.408, blue: 0.627, alpha: 1)),
                values: .init(color: NSColor(srgbRed: 0.153, green: 0.165, blue: 0.843, alpha: 1)),
                numbers: .init(color: NSColor(srgbRed: 0.153, green: 0.165, blue: 0.843, alpha: 1)),
                strings: .init(color: NSColor(srgbRed: 0.82, green: 0.184, blue: 0.106, alpha: 1)),
                characters: .init(color: NSColor(srgbRed: 0.153, green: 0.165, blue: 0.843, alpha: 1)),
                comments: .init(color: NSColor(srgbRed: 0.365, green: 0.42, blue: 0.475, alpha: 1)),
                mark: .init(
                    color: NSColor(srgbRed: 0.29, green: 0.333, blue: 0.376, alpha: 1),
                    weight: .bold
                ),
                preprocessor: .init(color: NSColor(srgbRed: 0.678, green: 0.239, blue: 0.643, alpha: 1))
            )
        case .dark:
            return EditorTheme(
                text: .init(color: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), weight: .medium),
                insertionPoint: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                invisibles: .init(color: NSColor(srgbRed: 0.45, green: 0.45, blue: 0.45, alpha: 1)),
                background: NSColor(srgbRed: 0.122, green: 0.122, blue: 0.141, alpha: 1),
                lineHighlight: NSColor(srgbRed: 0.176, green: 0.184, blue: 0.208, alpha: 1),
                selection: NSColor(srgbRed: 0.247, green: 0.388, blue: 0.545, alpha: 1),
                keywords: .init(
                    color: NSColor(srgbRed: 0.988, green: 0.373, blue: 0.639, alpha: 1),
                    weight: .bold
                ),
                commands: .init(
                    color: NSColor(srgbRed: 0.745, green: 0.541, blue: 0.173, alpha: 1),
                    weight: .medium
                ),
                types: .init(color: NSColor(srgbRed: 0.365, green: 0.847, blue: 1, alpha: 1), weight: .medium),
                attributes: .init(
                    color: NSColor(srgbRed: 0.745, green: 0.541, blue: 0.173, alpha: 1),
                    weight: .medium
                ),
                variables: .init(
                    color: NSColor(srgbRed: 0.404, green: 0.718, blue: 0.643, alpha: 1),
                    weight: .medium
                ),
                values: .init(color: NSColor(srgbRed: 0.816, green: 0.749, blue: 0.412, alpha: 1), weight: .medium),
                numbers: .init(color: NSColor(srgbRed: 0.816, green: 0.749, blue: 0.412, alpha: 1), weight: .medium),
                strings: .init(color: NSColor(srgbRed: 0.988, green: 0.416, blue: 0.365, alpha: 1), weight: .medium),
                characters: .init(
                    color: NSColor(srgbRed: 0.816, green: 0.749, blue: 0.412, alpha: 1),
                    weight: .medium
                ),
                comments: .init(
                    color: NSColor(srgbRed: 0.424, green: 0.475, blue: 0.525, alpha: 1),
                    weight: .medium
                ),
                mark: .init(
                    color: NSColor(srgbRed: 0.573, green: 0.631, blue: 0.694, alpha: 1),
                    weight: .bold
                ),
                preprocessor: .init(
                    color: NSColor(srgbRed: 0.988, green: 0.373, blue: 0.639, alpha: 1),
                    weight: .medium
                )
            )
        }
    }
}
