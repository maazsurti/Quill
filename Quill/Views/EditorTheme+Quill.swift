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
                text: .init(color: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.85)),
                insertionPoint: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
                invisibles: .init(color: NSColor(srgbRed: 0.8, green: 0.8, blue: 0.8, alpha: 1)),
                background: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                lineHighlight: NSColor(srgbRed: 0.909804, green: 0.94902, blue: 1, alpha: 1),
                selection: NSColor(srgbRed: 0.642038, green: 0.802669, blue: 0.999195, alpha: 1),
                keywords: .init(
                    color: NSColor(srgbRed: 0.607592, green: 0.137526, blue: 0.576284, alpha: 1),
                    weight: .semibold
                ),
                commands: .init(color: NSColor(srgbRed: 0.391471, green: 0.220311, blue: 0.124457, alpha: 1)),
                types: .init(color: NSColor(srgbRed: 0.109812, green: 0.272761, blue: 0.288691, alpha: 1)),
                typeDeclarations: .init(color: NSColor(srgbRed: 0.0431373, green: 0.309804, blue: 0.47451, alpha: 1)),
                declarationNames: .init(color: NSColor(srgbRed: 0.0588235, green: 0.407843, blue: 0.627451, alpha: 1)),
                attributes: .init(color: NSColor(srgbRed: 0.505801, green: 0.371396, blue: 0.012096, alpha: 1)),
                variables: .init(color: NSColor(srgbRed: 0.194184, green: 0.429349, blue: 0.454553, alpha: 1)),
                values: .init(color: NSColor(srgbRed: 0.194184, green: 0.429349, blue: 0.454553, alpha: 1)),
                numbers: .init(color: NSColor(srgbRed: 0.11, green: 0, blue: 0.81, alpha: 1)),
                strings: .init(color: NSColor(srgbRed: 0.77, green: 0.102, blue: 0.086, alpha: 1)),
                characters: .init(color: NSColor(srgbRed: 0.11, green: 0, blue: 0.81, alpha: 1)),
                comments: .init(color: NSColor(srgbRed: 0.36526, green: 0.421879, blue: 0.475154, alpha: 1)),
                mark: .init(
                    color: NSColor(srgbRed: 0.290196, green: 0.333333, blue: 0.376471, alpha: 1),
                    weight: .bold
                ),
                preprocessor: .init(color: NSColor(srgbRed: 0.391471, green: 0.220311, blue: 0.124457, alpha: 1))
            )
        case .dark:
            return EditorTheme(
                text: .init(color: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85), weight: .medium),
                insertionPoint: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                invisibles: .init(color: NSColor(srgbRed: 0.258298, green: 0.300954, blue: 0.355207, alpha: 1)),
                background: NSColor(srgbRed: 0.120543, green: 0.122844, blue: 0.141312, alpha: 1),
                lineHighlight: NSColor(srgbRed: 0.138526, green: 0.146864, blue: 0.169283, alpha: 1),
                selection: NSColor(srgbRed: 0.317647, green: 0.356862, blue: 0.439215, alpha: 1),
                keywords: .init(
                    color: NSColor(srgbRed: 0.988394, green: 0.37355, blue: 0.638329, alpha: 1),
                    weight: .bold
                ),
                commands: .init(
                    color: NSColor(srgbRed: 0.991311, green: 0.560764, blue: 0.246107, alpha: 1),
                    weight: .medium
                ),
                types: .init(color: NSColor(srgbRed: 0.621449, green: 0.943864, blue: 0.868194, alpha: 1), weight: .medium),
                typeDeclarations: .init(color: NSColor(srgbRed: 0.362946, green: 0.846428, blue: 0.998966, alpha: 1), weight: .medium),
                declarationNames: .init(color: NSColor(srgbRed: 0.254902, green: 0.631373, blue: 0.752941, alpha: 1), weight: .medium),
                attributes: .init(
                    color: NSColor(srgbRed: 0.74902, green: 0.521569, blue: 0.333333, alpha: 1),
                    weight: .medium
                ),
                variables: .init(
                    color: NSColor(srgbRed: 0.405383, green: 0.717051, blue: 0.642088, alpha: 1),
                    weight: .medium
                ),
                values: .init(color: NSColor(srgbRed: 0.405383, green: 0.717051, blue: 0.642088, alpha: 1), weight: .medium),
                numbers: .init(color: NSColor(srgbRed: 0.814983, green: 0.749393, blue: 0.412334, alpha: 1), weight: .medium),
                strings: .init(color: NSColor(srgbRed: 0.989117, green: 0.41558, blue: 0.365684, alpha: 1), weight: .medium),
                characters: .init(
                    color: NSColor(srgbRed: 0.815686, green: 0.74902, blue: 0.411765, alpha: 1),
                    weight: .medium
                ),
                comments: .init(
                    color: NSColor(srgbRed: 0.423943, green: 0.474618, blue: 0.525183, alpha: 1),
                    weight: .medium
                ),
                mark: .init(
                    color: NSColor(srgbRed: 0.572549, green: 0.631373, blue: 0.694118, alpha: 1),
                    weight: .bold
                ),
                preprocessor: .init(
                    color: NSColor(srgbRed: 0.991311, green: 0.560764, blue: 0.246107, alpha: 1),
                    weight: .medium
                )
            )
        }
    }
}
