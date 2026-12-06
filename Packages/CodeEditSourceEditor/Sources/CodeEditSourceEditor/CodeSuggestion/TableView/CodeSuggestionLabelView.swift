//
//  CodeSuggestionLabelView.swift
//  CodeEditSourceEditor
//
//  Created by Khan Winter on 7/24/25.
//

import AppKit
import SwiftUI

struct CodeSuggestionLabelView: View {
    static let HORIZONTAL_PADDING: CGFloat = 13
    static let BADGE_SIZE: CGFloat = 15

    let suggestion: CodeSuggestionEntry
    let labelColor: NSColor
    let secondaryLabelColor: NSColor
    let font: NSFont

    private var highlightedLabel: AttributedString {
        var text = AttributedString(suggestion.label)
        for range in suggestion.matchedLabelRanges {
            guard let stringRange = Range(range, in: suggestion.label),
                  let attributedRange = Range(stringRange, in: text) else { continue }
            text[attributedRange].foregroundColor = Color.accentColor
            text[attributedRange].font = Font(font).weight(.semibold)
        }
        return text
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            if let badge = suggestion.badge {
                Text(badge)
                    .font(.system(size: font.pointSize - 2, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: Self.BADGE_SIZE, height: Self.BADGE_SIZE)
                    .background(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(suggestion.deprecated ? Color.gray : suggestion.imageColor)
                    )
            } else {
                suggestion.image
                    .font(.system(size: font.pointSize + 2))
                    .foregroundStyle(
                        .white,
                        suggestion.deprecated ? .gray : suggestion.imageColor
                    )
            }

            HStack(spacing: 4) {
                Text(highlightedLabel)
                    .foregroundStyle(suggestion.deprecated ? Color(secondaryLabelColor) : Color(labelColor))

                if let detail = suggestion.detail {
                    Text(detail)
                        .foregroundStyle(Color(secondaryLabelColor))
                }
            }
            .font(Font(font))
            .lineLimit(1)

            Spacer(minLength: 8)

            if let trailingDetail = suggestion.trailingDetail {
                Text(trailingDetail)
                    .font(Font(font))
                    .foregroundStyle(Color(secondaryLabelColor))
                    .lineLimit(1)
            }

            if suggestion.deprecated {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: font.pointSize + 2))
                    .foregroundStyle(Color(labelColor), Color(secondaryLabelColor))
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, Self.HORIZONTAL_PADDING)
        .buttonStyle(PlainButtonStyle())
    }
}
