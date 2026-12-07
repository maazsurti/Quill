//
//  JumpToDefinitionLink.swift
//  CodeEditSourceEditor
//
//  Created by Khan Winter on 7/23/25.
//

import Foundation
import SwiftUI

public struct JumpToDefinitionLink: Identifiable, Sendable, CodeSuggestionEntry {
    public var id: String { "\(url?.absoluteString ?? ""):\(targetRange.start.line):\(label)" }
    /// Leave as `nil` if the link is in the same document.
    public let url: URL?
    public var targetPosition: CursorPosition? {
        targetRange
    }
    public let targetRange: CursorPosition
    public let targetEnd: CursorPosition

    public let label: String
    public let detail: String?
    public let section: Int
    public let isGeneratedInterface: Bool
    public let documentation: String?

    public let sourcePreview: String?
    public let image: Image
    public let imageColor: Color

    public var pathComponents: [String]? { nil }
    public var deprecated: Bool { false }

    public init(
        url: URL?,
        targetRange: CursorPosition,
        targetEnd: CursorPosition,
        label: String,
        detail: String?,
        section: Int,
        isGeneratedInterface: Bool,
        sourcePreview: String,
        documentation: String?,
        image: Image = Image(systemName: "dot.square.fill"),
        imageColor: Color = Color(NSColor.lightGray)
    ) {
        self.url = url
        self.targetRange = targetRange
        self.targetEnd = targetEnd
        self.label = label
        self.detail = detail
        self.section = section
        self.isGeneratedInterface = isGeneratedInterface
        self.documentation = documentation
        self.sourcePreview = sourcePreview
        self.image = image
        self.imageColor = imageColor
    }
}
