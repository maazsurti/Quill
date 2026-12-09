//
//  EditorTheme.swift
//  CodeEditSourceEditor
//
//  Created by Lukas Pistrol on 29.05.22.
//

import SwiftUI

/// A collection of attributes used for syntax highlighting and other colors for the editor.
///
/// Attributes of a theme that do not apply to text (background, line highlight) are a single `NSColor` for simplicity.
/// All other attributes use the ``EditorTheme/Attribute`` type to store
public struct EditorTheme: Equatable {
    /// Represents attributes that can be applied to style text.
    public struct Attribute: Equatable, Hashable, Sendable {
        public enum Weight: Int, Sendable, CaseIterable {
            case regular
            case medium
            case semibold
            case bold

            var fontWeight: NSFont.Weight {
                switch self {
                case .regular: .regular
                case .medium: .medium
                case .semibold: .semibold
                case .bold: .bold
                }
            }

            var managerWeight: Int {
                switch self {
                case .regular: 5
                case .medium: 6
                case .semibold: 8
                case .bold: 9
                }
            }
        }

        public let color: NSColor
        public let weight: Weight
        public let italic: Bool
        public let strikethrough: Bool
        public let proportional: Bool

        public init(
            color: NSColor,
            weight: Weight = .regular,
            italic: Bool = false,
            strikethrough: Bool = false,
            proportional: Bool = false
        ) {
            self.color = color
            self.weight = weight
            self.italic = italic
            self.strikethrough = strikethrough
            self.proportional = proportional
        }

        public init(color: NSColor, bold: Bool, italic: Bool = false, strikethrough: Bool = false) {
            self.init(color: color, weight: bold ? .bold : .regular, italic: italic, strikethrough: strikethrough)
        }
    }

    public var text: Attribute
    public var insertionPoint: NSColor
    public var invisibles: Attribute
    public var background: NSColor
    public var lineHighlight: NSColor
    public var selection: NSColor
    public var keywords: Attribute
    public var commands: Attribute
    public var types: Attribute
    public var typeDeclarations: Attribute
    public var declarationNames: Attribute
    public var attributes: Attribute
    public var variables: Attribute
    public var values: Attribute
    public var numbers: Attribute
    public var strings: Attribute
    public var characters: Attribute
    public var comments: Attribute
    public var mark: Attribute
    public var preprocessor: Attribute

    public init(
        text: Attribute,
        insertionPoint: NSColor,
        invisibles: Attribute,
        background: NSColor,
        lineHighlight: NSColor,
        selection: NSColor,
        keywords: Attribute,
        commands: Attribute,
        types: Attribute,
        typeDeclarations: Attribute? = nil,
        declarationNames: Attribute? = nil,
        attributes: Attribute,
        variables: Attribute,
        values: Attribute,
        numbers: Attribute,
        strings: Attribute,
        characters: Attribute,
        comments: Attribute,
        mark: Attribute,
        preprocessor: Attribute
    ) {
        self.text = text
        self.insertionPoint = insertionPoint
        self.invisibles = invisibles
        self.background = background
        self.lineHighlight = lineHighlight
        self.selection = selection
        self.keywords = keywords
        self.commands = commands
        self.types = types
        self.typeDeclarations = typeDeclarations ?? types
        self.declarationNames = declarationNames ?? variables
        self.attributes = attributes
        self.variables = variables
        self.values = values
        self.numbers = numbers
        self.strings = strings
        self.characters = characters
        self.comments = comments
        self.mark = mark
        self.preprocessor = preprocessor
    }

    /// Maps a capture type to the attributes for that capture determined by the theme.
    /// - Parameter capture: The capture to map to.
    /// - Returns: Theme attributes for the capture.
    private func mapCapture(_ capture: CaptureName?) -> Attribute {
        switch capture {
        case .include, .constructor, .keyword, .boolean, .variableBuiltin,
                .keywordReturn, .keywordFunction, .repeat, .conditional, .tag:
            return keywords
        case .comment: return comments
        case .docComment:
            return Attribute(color: comments.color, weight: .regular, proportional: true)
        case .mark: return mark
        case .preprocessor: return preprocessor
        case .docKeyword: return mark
        case .typeDeclaration: return typeDeclarations
        case .declarationOther: return declarationNames
        case .attribute: return attributes
        case .plain: return text
        case .variable, .property: return variables
        case .function, .method: return variables
        case .emphasis:
            return Attribute(color: variables.color, weight: variables.weight, italic: true)
        case .strong:
            return Attribute(color: variables.color, weight: maximumWeight(variables.weight, .bold))
        case .strikethrough:
            return Attribute(
                color: comments.color,
                weight: comments.weight,
                strikethrough: true
            )
        case .number, .float: return numbers
        case .string: return strings
        case .type: return types
        case .parameter: return variables
        case .typeAlternate: return attributes
        default: return text
        }
    }

    private func maximumWeight(_ lhs: Attribute.Weight, _ rhs: Attribute.Weight) -> Attribute.Weight {
        lhs.rawValue >= rhs.rawValue ? lhs : rhs
    }

    /// Get the color from ``theme`` for the specified capture name.
    /// - Parameter capture: The capture name
    /// - Returns: A `NSColor`
    func colorFor(_ capture: CaptureName?) -> NSColor {
        return mapCapture(capture).color
    }

    func strikethroughFor(_ capture: CaptureName?) -> Bool {
        return mapCapture(capture).strikethrough
    }

    func fontFor(for capture: CaptureName?, from font: NSFont) -> NSFont {
        let attributes = mapCapture(capture)
        var resultFont: NSFont
        if attributes.proportional {
            resultFont = NSFont.systemFont(ofSize: font.pointSize, weight: attributes.weight.fontWeight)
        } else {
            resultFont = Self.font(from: font, weight: attributes.weight)
        }

        if attributes.italic {
            resultFont = NSFontManager.shared.convert(resultFont, toHaveTrait: .italicFontMask)
        }

        return resultFont
    }

    static func docCommentMarkerLength(in text: String) -> Int {
        for prefix in ["///", "//!", "/**"] where text.hasPrefix(prefix) {
            var length = prefix.utf16.count
            if text.dropFirst(prefix.count).first == " " {
                length += 1
            }
            return min(length, text.utf16.count)
        }
        return 0
    }

    private static func font(from font: NSFont, weight: Attribute.Weight) -> NSFont {
        guard weight != .regular else {
            return font
        }

        if font.fontName.hasPrefix(".AppleSystemUIFontMonospaced") {
            return NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: weight.fontWeight)
        }

        let descriptor = font.fontDescriptor.addingAttributes([
            .traits: [NSFontDescriptor.TraitKey.weight: weight.fontWeight]
        ])
        if let candidate = NSFont(descriptor: descriptor, size: font.pointSize),
           NSFontManager.shared.weight(of: candidate) == weight.managerWeight {
            return candidate
        }

        let members = NSFontManager.shared.availableMembers(ofFontFamily: font.familyName ?? "") ?? []
        let target = weight.managerWeight
        let nearest = members
            .compactMap { member -> (name: String, weight: Int)? in
                guard member.count >= 3, let name = member[0] as? String, let value = member[2] as? Int else {
                    return nil
                }
                return (name, value)
            }
            .min { abs($0.weight - target) < abs($1.weight - target) }
        guard let nearest, let face = NSFont(name: nearest.name, size: font.pointSize) else {
            return font
        }
        return face
    }
}
