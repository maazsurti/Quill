import Foundation
import Testing

struct UnifiedDiffParserTests {
    @Test func parsesModifiedFileWithLineNumbers() throws {
        let diff = try #require(
            UnifiedDiffParser.parse(
                """
                diff --git a/Sources/A.swift b/Sources/A.swift
                index 1111111..2222222 100644
                --- a/Sources/A.swift
                +++ b/Sources/A.swift
                @@ -1,3 +1,3 @@
                 struct A {
                -    let value = 1
                +    let value = 2
                 }
                """
            ).first
        )

        #expect(diff.oldPath == "Sources/A.swift")
        #expect(diff.newPath == "Sources/A.swift")
        #expect(diff.isBinary == false)
        #expect(diff.hunks.count == 1)

        let hunk = try #require(diff.hunks.first)
        #expect(hunk.header == "@@ -1,3 +1,3 @@")
        #expect(hunk.lines.count == 4)
        #expect(hunk.lines.map(\.kind) == [.context, .deletion, .addition, .context])
        #expect(hunk.lines.map(\.text) == ["struct A {", "    let value = 1", "    let value = 2", "}"])
        #expect(hunk.lines.map(\.oldNumber) == [1, 2, nil, 3])
        #expect(hunk.lines.map(\.newNumber) == [1, nil, 2, 3])
        #expect(Set(hunk.lines.map(\.id)).count == 4)
    }

    @Test func parsesAddedFileAgainstDevNull() throws {
        let diff = try #require(
            UnifiedDiffParser.parse(
                """
                diff --git a/Sources/New.swift b/Sources/New.swift
                new file mode 100644
                index 0000000..3333333
                --- /dev/null
                +++ b/Sources/New.swift
                @@ -0,0 +1,2 @@
                +struct New {}
                +// end
                """
            ).first
        )

        #expect(diff.oldPath == nil)
        #expect(diff.newPath == "Sources/New.swift")
        #expect(diff.hunks.count == 1)
        #expect(diff.hunks[0].lines.allSatisfy { $0.kind == .addition })
        #expect(diff.hunks[0].lines.map(\.newNumber) == [1, 2])
    }

    @Test func parsesDeletedFile() throws {
        let diff = try #require(
            UnifiedDiffParser.parse(
                """
                diff --git a/Sources/Old.swift b/Sources/Old.swift
                deleted file mode 100644
                index 4444444..0000000
                --- a/Sources/Old.swift
                +++ /dev/null
                @@ -1,1 +0,0 @@
                -struct Old {}
                """
            ).first
        )

        #expect(diff.oldPath == "Sources/Old.swift")
        #expect(diff.newPath == nil)
        #expect(diff.hunks.count == 1)
        #expect(diff.hunks[0].lines.first?.kind == .deletion)
        #expect(diff.hunks[0].lines.first?.oldNumber == 1)
    }

    @Test func parsesRenameWithoutHunks() throws {
        let diff = try #require(
            UnifiedDiffParser.parse(
                """
                diff --git a/Sources/Before.swift b/Sources/After.swift
                similarity index 100%
                rename from Sources/Before.swift
                rename to Sources/After.swift
                """
            ).first
        )

        #expect(diff.oldPath == "Sources/Before.swift")
        #expect(diff.newPath == "Sources/After.swift")
        #expect(diff.hunks.isEmpty)
        #expect(diff.isBinary == false)
    }

    @Test func flagsBinaryFiles() throws {
        let diff = try #require(
            UnifiedDiffParser.parse(
                """
                diff --git a/Assets/Icon.icns b/Assets/Icon.icns
                index 5555555..6666666 100644
                Binary files a/Assets/Icon.icns and b/Assets/Icon.icns differ
                """
            ).first
        )

        #expect(diff.isBinary == true)
        #expect(diff.oldPath == "Assets/Icon.icns")
        #expect(diff.hunks.isEmpty)
    }

    @Test func parsesMultipleHunksAndFiles() throws {
        let diffs = UnifiedDiffParser.parse(
            """
            diff --git a/A.swift b/A.swift
            index 1111111..2222222 100644
            --- a/A.swift
            +++ b/A.swift
            @@ -1,2 +1,2 @@
             one
            -two
            +two changed
            @@ -20,2 +20,2 @@
             twenty
            -twentyone
            +twentyone changed
            diff --git a/B.swift b/B.swift
            index 3333333..4444444 100644
            --- a/B.swift
            +++ b/B.swift
            @@ -5,1 +5,1 @@
            -old
            +new
            """
        )

        #expect(diffs.count == 2)
        #expect(diffs[0].hunks.count == 2)
        #expect(diffs[0].hunks[1].header == "@@ -20,2 +20,2 @@")
        #expect(diffs[0].hunks[1].lines.map(\.oldNumber) == [20, 21, nil])
        #expect(diffs[1].newPath == "B.swift")
        #expect(diffs[1].hunks[0].lines.map(\.newNumber) == [nil, 5])
    }

    @Test func ignoresNoNewlineMarker() throws {
        let diff = try #require(
            UnifiedDiffParser.parse(
                """
                diff --git a/A.swift b/A.swift
                --- a/A.swift
                +++ b/A.swift
                @@ -1,1 +1,1 @@
                -old
                \\ No newline at end of file
                +new
                \\ No newline at end of file
                """
            ).first
        )

        #expect(diff.hunks[0].lines.map(\.kind) == [.deletion, .addition])
        #expect(diff.hunks[0].lines.count == 2)
    }

    @Test func keepsLineAndHunkIDsUniqueAcrossFiles() throws {
        let diffs = UnifiedDiffParser.parse(
            """
            diff --git a/A.swift b/A.swift
            --- a/A.swift
            +++ b/A.swift
            @@ -1,2 +1,2 @@
             one
            -two
            +two changed
            diff --git a/B.swift b/B.swift
            --- a/B.swift
            +++ b/B.swift
            @@ -1,2 +1,2 @@
             one
            -two
            +two changed
            """
        )

        let lines = diffs.flatMap { $0.hunks.flatMap(\.lines) }
        let hunks = diffs.flatMap(\.hunks)
        #expect(lines.count == 6)
        #expect(Set(lines.map(\.id)).count == lines.count)
        #expect(Set(hunks.map(\.id)).count == hunks.count)
    }

    @Test func returnsNothingForEmptyInput() {
        #expect(UnifiedDiffParser.parse("").isEmpty)
        #expect(UnifiedDiffParser.parse("not a diff at all\nsecond line").isEmpty)
    }
}
