import AppKit
import XCTest

final class ShortcutComboTests: XCTestCase {
    func testGlyphOrder() {
        let combo = ShortcutCombo(key: "s", modifiers: [.command, .option, .shift, .control])
        XCTAssertEqual(combo.glyphs, "⌃⌥⇧⌘S")
    }

    func testGlyphNamedKeys() {
        XCTAssertEqual(ShortcutCombo(key: "return", modifiers: [.command]).glyphs, "⌘↩")
        XCTAssertEqual(ShortcutCombo(key: "space", modifiers: [.command]).glyphs, "⌘Space")
        XCTAssertEqual(ShortcutCombo(key: "`", modifiers: [.control]).glyphs, "⌃`")
    }

    func testFunctionKeyDetection() {
        XCTAssertTrue(ShortcutCombo(key: "f5", modifiers: []).isFunctionKey)
        XCTAssertFalse(ShortcutCombo(key: "5", modifiers: []).isFunctionKey)
        XCTAssertFalse(ShortcutCombo(key: "f", modifiers: []).isFunctionKey)
    }

    func testKeyboardShortcutRequiresSupportedKey() {
        XCTAssertNotNil(ShortcutCombo(key: "k", modifiers: [.command]).keyboardShortcut)
        XCTAssertNil(ShortcutCombo(key: "volumeUp", modifiers: [.command]).keyboardShortcut)
    }
}

final class ShortcutOverridesCodecTests: XCTestCase {
    func testRoundTrip() {
        let overrides: [ShortcutAction: ShortcutOverride] = [
            .build: ShortcutOverride(combo: ShortcutCombo(key: "u", modifiers: [.command, .shift])),
            .stop: .cleared,
        ]
        let data = try! XCTUnwrap(ShortcutOverridesCodec.encode(overrides))
        let decoded = ShortcutOverridesCodec.decode(data)
        XCTAssertEqual(decoded, overrides)
        XCTAssertNil(ShortcutPolicy.effective(for: .stop, overrides: decoded))
    }

    func testDefaultsAreNotEncoded() {
        let overrides: [ShortcutAction: ShortcutOverride] = [
            .build: ShortcutOverride(combo: ShortcutAction.build.defaultShortcut!),
        ]
        let data = try! XCTUnwrap(ShortcutOverridesCodec.encode(overrides))
        XCTAssertTrue(ShortcutOverridesCodec.decode(data).isEmpty)
    }

    func testCorruptDataFallsBackToDefaults() {
        let corrupt = Data("{not json}".utf8)
        let decoded = ShortcutOverridesCodec.decode(corrupt)
        XCTAssertTrue(decoded.isEmpty)
        XCTAssertEqual(
            ShortcutPolicy.effective(for: .build, overrides: decoded),
            ShortcutAction.build.defaultShortcut
        )
    }

    func testUnknownActionNamesAreIgnored() {
        let json = #"{"someRemovedAction":{"key":"x","modifiers":{"rawValue":8}}}"#
        let decoded = ShortcutOverridesCodec.decode(Data(json.utf8))
        XCTAssertTrue(decoded.isEmpty)
    }
}

final class ShortcutPolicyTests: XCTestCase {
    func testEffectivePrefersOverride() {
        let overrides: [ShortcutAction: ShortcutOverride] = [
            .run: ShortcutOverride(combo: ShortcutCombo(key: "u", modifiers: [.command, .option])),
        ]
        XCTAssertEqual(
            ShortcutPolicy.effective(for: .run, overrides: overrides),
            ShortcutCombo(key: "u", modifiers: [.command, .option])
        )
        XCTAssertEqual(
            ShortcutPolicy.effective(for: .build, overrides: overrides),
            ShortcutAction.build.defaultShortcut
        )
        XCTAssertTrue(ShortcutPolicy.isCustomized(.run, overrides: overrides))
        XCTAssertFalse(ShortcutPolicy.isCustomized(.build, overrides: overrides))
    }

    func testClearedShortcutIsNone() {
        let overrides: [ShortcutAction: ShortcutOverride] = [.build: .cleared]
        XCTAssertNil(ShortcutPolicy.effective(for: .build, overrides: overrides))
    }

    func testRejectsCombinationWithoutCommandOrControl() {
        let combo = ShortcutCombo(key: "b", modifiers: [.shift])
        XCTAssertEqual(
            ShortcutPolicy.rejection(for: combo, action: .build, overrides: [:]),
            .needsModifier
        )
    }

    func testFunctionKeyNeedsNoCommand() {
        XCTAssertNil(
            ShortcutPolicy.rejection(
                for: ShortcutCombo(key: "f5", modifiers: []),
                action: .build,
                overrides: [:]
            )
        )
    }

    func testRejectsReservedCombinations() {
        for combo in ShortcutPolicy.reserved {
            XCTAssertEqual(
                ShortcutPolicy.rejection(for: combo, action: .build, overrides: [:]),
                .reserved,
                "\(combo.glyphs) should be reserved"
            )
        }
    }

    func testRejectsConflictWithAnotherAction() {
        let combo = ShortcutCombo(key: "r", modifiers: [.command])
        XCTAssertEqual(
            ShortcutPolicy.rejection(for: combo, action: .build, overrides: [:]),
            .conflict(.run)
        )
    }

    func testConflictUsesOverrideValue() {
        let overrides: [ShortcutAction: ShortcutOverride] = [
            .run: ShortcutOverride(combo: ShortcutCombo(key: "u", modifiers: [.command])),
        ]
        let combo = ShortcutCombo(key: "u", modifiers: [.command])
        XCTAssertEqual(
            ShortcutPolicy.rejection(for: combo, action: .build, overrides: overrides),
            .conflict(.run)
        )
        XCTAssertNil(
            ShortcutPolicy.rejection(
                for: ShortcutCombo(key: "r", modifiers: [.command]),
                action: .build,
                overrides: overrides
            )
        )
    }

    func testAssignmentToOwnActionIsNotAConflict() {
        let combo = ShortcutAction.save.defaultShortcut!
        XCTAssertNil(ShortcutPolicy.rejection(for: combo, action: .save, overrides: [:]))
    }

    func testNoDuplicateDefaults() {
        var seen: [ShortcutCombo: ShortcutAction] = [:]
        for action in ShortcutAction.allCases {
            guard let combo = action.defaultShortcut else {
                XCTFail("\(action.rawValue) has no default shortcut")
                continue
            }
            if let existing = seen[combo] {
                XCTFail("\(action.rawValue) collides with \(existing.rawValue) on \(combo.glyphs)")
            }
            seen[combo] = action
            XCTAssertFalse(
                ShortcutPolicy.reserved.contains(combo),
                "\(action.rawValue) uses reserved \(combo.glyphs)"
            )
        }
    }

    func testProductMenuDefaults() {
        XCTAssertEqual(ShortcutAction.build.defaultShortcut?.glyphs, "⌘B")
        XCTAssertEqual(ShortcutAction.run.defaultShortcut?.glyphs, "⌘R")
        XCTAssertEqual(ShortcutAction.runWithoutBuilding.defaultShortcut?.glyphs, "⌃⌘R")
        XCTAssertEqual(ShortcutAction.test.defaultShortcut?.glyphs, "⌘U")
        XCTAssertEqual(ShortcutAction.stop.defaultShortcut?.glyphs, "⌘.")
        XCTAssertEqual(ShortcutAction.cleanBuildFolder.defaultShortcut?.glyphs, "⇧⌘K")
        XCTAssertEqual(ShortcutAction.runWithoutBuilding.group, .product)
        XCTAssertEqual(ShortcutAction.test.group, .product)
        XCTAssertEqual(ShortcutAction.test.title, "Test")
        XCTAssertEqual(ShortcutAction.runWithoutBuilding.title, "Run Without Building")
    }

    func testRunWithoutBuildingDiffersFromRun() {
        XCTAssertNotEqual(
            ShortcutAction.runWithoutBuilding.defaultShortcut,
            ShortcutAction.run.defaultShortcut
        )
        XCTAssertNotEqual(
            ShortcutAction.test.defaultShortcut,
            ShortcutAction.build.defaultShortcut
        )
    }

    func testOverridesSurviveForNewActions() {
        let overrides: [ShortcutAction: ShortcutOverride] = [
            .test: ShortcutOverride(combo: ShortcutCombo(key: "u", modifiers: [.command, .shift])),
            .runWithoutBuilding: .cleared,
        ]
        let data = try! XCTUnwrap(ShortcutOverridesCodec.encode(overrides))
        let decoded = ShortcutOverridesCodec.decode(data)

        XCTAssertEqual(
            ShortcutPolicy.effective(for: .test, overrides: decoded),
            ShortcutCombo(key: "u", modifiers: [.command, .shift])
        )
        XCTAssertNil(ShortcutPolicy.effective(for: .runWithoutBuilding, overrides: decoded))
    }

    func testDefaultShortcutsAreValid() {
        for action in ShortcutAction.allCases {
            guard let combo = action.defaultShortcut else { continue }
            XCTAssertNil(
                ShortcutPolicy.rejection(for: combo, action: action, overrides: [:]),
                "\(action.rawValue) default is not assignable"
            )
        }
    }
}

final class LineCommentsTests: XCTestCase {
    func testAddsCommentWithIndentationPreserved() {
        let text = "let a = 1\n    let b = 2\n"
        let edit = LineComments.toggle(in: text, selectedRange: NSRange(location: 0, length: 21))
        XCTAssertEqual(edit?.replacement, "// let a = 1\n    // let b = 2\n")
    }

    func testRemovesComment() {
        let text = "// let a = 1\n"
        let edit = LineComments.toggle(in: text, selectedRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(edit?.replacement, "let a = 1\n")
    }

    func testTogglesOnlySelectedLines() {
        let text = "one\ntwo\nthree\n"
        let edit = LineComments.toggle(in: text, selectedRange: NSRange(location: 4, length: 4))
        XCTAssertEqual(edit?.replacement, "// two\n")
        XCTAssertEqual(edit?.range, NSRange(location: 4, length: 4))
    }

    func testMixedSelectionCommentsEveryLine() {
        let text = "// one\ntwo\n"
        let edit = LineComments.toggle(in: text, selectedRange: NSRange(location: 0, length: 10))
        XCTAssertEqual(edit?.replacement, "// // one\n// two\n")
    }

    func testEmptyLinesAreLeftAlone() {
        let text = "one\n\n"
        let edit = LineComments.toggle(in: text, selectedRange: NSRange(location: 0, length: 5))
        XCTAssertEqual(edit?.replacement, "// one\n\n")
    }

    func testBlankSelectionReturnsNil() {
        XCTAssertNil(LineComments.toggle(in: "\n", selectedRange: NSRange(location: 0, length: 0)))
    }
}

final class LineCommentsMultiRangeTests: XCTestCase {
    func testMultiLineSelectionCommentsEveryLine() {
        let text = "one\ntwo\nthree\n"
        let edits = LineComments.toggle(in: text, selectedRanges: [NSRange(location: 0, length: 13)])
        XCTAssertEqual(edits.map(\.replacement), ["// one", "// two", "// three"])
        XCTAssertEqual(edits.map(\.range), [
            NSRange(location: 0, length: 3),
            NSRange(location: 4, length: 3),
            NSRange(location: 8, length: 5),
        ])
    }

    func testMultipleCursorsCommentTheirOwnLinesOnly() {
        let text = "one\ntwo\nthree\n"
        let edits = LineComments.toggle(in: text, selectedRanges: [
            NSRange(location: 0, length: 0),
            NSRange(location: 8, length: 0),
        ])
        XCTAssertEqual(edits.map(\.replacement), ["// one", "// three"])
        XCTAssertEqual(edits.map(\.range), [
            NSRange(location: 0, length: 3),
            NSRange(location: 8, length: 5),
        ])
    }

    func testDuplicateLinesAcrossOverlappingRangesAreEditedOnce() {
        let text = "one\ntwo\n"
        let edits = LineComments.toggle(in: text, selectedRanges: [
            NSRange(location: 0, length: 4),
            NSRange(location: 4, length: 0),
        ])
        XCTAssertEqual(edits.map(\.range), [
            NSRange(location: 0, length: 3),
            NSRange(location: 4, length: 3),
        ])
    }

    func testMixedCommentedAndUncommentedRangesFollowTheirOwnBlock() {
        let text = "// one\ntwo\nthree\n"
        let edits = LineComments.toggle(in: text, selectedRanges: [
            NSRange(location: 0, length: 0),
            NSRange(location: 7, length: 0),
        ])
        XCTAssertEqual(edits.map(\.replacement), ["one", "// two"])
        XCTAssertEqual(edits.map(\.range), [
            NSRange(location: 0, length: 6),
            NSRange(location: 7, length: 3),
        ])
    }

    func testBlankLinesAreSkipped() {
        let text = "one\n\n"
        let edits = LineComments.toggle(in: text, selectedRanges: [NSRange(location: 0, length: 5)])
        XCTAssertEqual(edits.map(\.replacement), ["// one"])
    }

    func testCaretsLandAtTheStartOfEachEditedBlock() {
        let text = "one\ntwo\n"
        let edits = LineComments.toggle(in: text, selectedRanges: [NSRange(location: 4, length: 3)])
        let carets = LineComments.carets(
            in: text,
            selectedRanges: [NSRange(location: 4, length: 3)],
            after: edits
        )
        XCTAssertEqual(carets, [NSRange(location: 4, length: 0)])
    }

    func testCaretsShiftWhenEarlierBlocksGrow() {
        let text = "// one\ntwo\n"
        let edits = LineComments.toggle(in: text, selectedRanges: [
            NSRange(location: 0, length: 0),
            NSRange(location: 7, length: 0),
        ])
        let carets = LineComments.carets(
            in: text,
            selectedRanges: [
                NSRange(location: 0, length: 0),
                NSRange(location: 7, length: 0),
            ],
            after: edits
        )
        XCTAssertEqual(carets, [
            NSRange(location: 0, length: 0),
            NSRange(location: 4, length: 0),
        ])
    }

    func testEmptySelectionListProducesNoEdits() {
        XCTAssertTrue(LineComments.toggle(in: "one\n", selectedRanges: []).isEmpty)
    }
}

final class EditorFontSizeTests: XCTestCase {
    func testClampAndSteps() {
        XCTAssertEqual(EditorFontSize.bigger(EditorFontSize.maximum), EditorFontSize.maximum)
        XCTAssertEqual(EditorFontSize.smaller(EditorFontSize.minimum), EditorFontSize.minimum)
        XCTAssertEqual(EditorFontSize.bigger(13), 14)
        XCTAssertEqual(EditorFontSize.smaller(13), 12)
        XCTAssertEqual(EditorFontSize.clamp(2), EditorFontSize.minimum)
    }
}

final class LineCommentsSyntaxTests: XCTestCase {
    func testUsesHashForYAML() {
        let syntax = LineComments.Syntax(line: "#", block: ("", ""))
        let text = "name: Quill\n"
        let edit = LineComments.toggle(in: text, selectedRange: NSRange(location: 0, length: 0), syntax: syntax)
        XCTAssertEqual(edit?.replacement, "# name: Quill\n")
        let removed = LineComments.toggle(in: edit?.replacement ?? "", selectedRange: NSRange(location: 0, length: 0), syntax: syntax)
        XCTAssertEqual(removed?.replacement, "name: Quill\n")
    }

    func testUsesMarkupCommentForPlist() {
        let syntax = LineComments.Syntax(line: "", block: ("<!--", "-->"))
        let edit = LineComments.toggle(in: "<dict/>\n", selectedRange: NSRange(location: 0, length: 0), syntax: syntax)
        XCTAssertEqual(edit?.replacement, "<!-- <dict/> -->\n")
        let removed = LineComments.toggle(in: edit?.replacement ?? "", selectedRange: NSRange(location: 0, length: 0), syntax: syntax)
        XCTAssertEqual(removed?.replacement, "<dict/>\n")
    }

    func testPlainTextIsLeftAlone() {
        let syntax = LineComments.Syntax(line: "", block: ("", ""))
        XCTAssertNil(LineComments.toggle(in: "hello\n", selectedRange: NSRange(location: 0, length: 0), syntax: syntax))
    }
}
