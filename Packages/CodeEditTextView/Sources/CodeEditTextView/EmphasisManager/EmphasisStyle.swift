//
//  EmphasisStyle.swift
//  CodeEditTextView
//
//  Created by Khan Winter on 3/31/25.
//

import AppKit

/// Defines the style of emphasis to apply to text ranges
public enum EmphasisStyle: Equatable {
    /// Standard emphasis with background color
    case standard
    /// Underline emphasis with a line color
    case underline(color: NSColor)
    case dottedUnderline(color: NSColor)
    case squiggle(color: NSColor)
    /// Outline emphasis with a border color
    case outline(color: NSColor, fill: Bool = false)
    /// Temporary background emphasis with a rounded rect
    case highlight(color: NSColor, cornerRadius: CGFloat = 4)

    public static func == (lhs: EmphasisStyle, rhs: EmphasisStyle) -> Bool {
        switch (lhs, rhs) {
        case (.standard, .standard):
            return true
        case (.underline(let lhsColor), .underline(let rhsColor)):
            return lhsColor == rhsColor
        case (.dottedUnderline(let lhsColor), .dottedUnderline(let rhsColor)):
            return lhsColor == rhsColor
        case (.squiggle(let lhsColor), .squiggle(let rhsColor)):
            return lhsColor == rhsColor
        case let (.outline(lhsColor, lhsFill), .outline(rhsColor, rhsFill)):
            return lhsColor == rhsColor && lhsFill == rhsFill
        case let (.highlight(lhsColor, lhsRadius), .highlight(rhsColor, rhsRadius)):
            return lhsColor == rhsColor && lhsRadius == rhsRadius
        default:
            return false
        }
    }

    var shapeRadius: CGFloat {
        switch self {
        case .standard:
            4
        case .underline, .dottedUnderline, .squiggle:
            0
        case .outline:
            2.5
        case .highlight(_, let cornerRadius):
            cornerRadius
        }
    }
}
