import Foundation
import LanguageServerProtocol
import QuillLanguageServer
import Testing

struct LanguageServerIntegrationTests {
    private static var sourceKitPath: String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["--find", "sourcekit-lsp"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            return ""
        }
    }

    private static func makePackage() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-lsp-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/Sample"),
            withIntermediateDirectories: true
        )
        try """
        // swift-tools-version: 6.0
        import PackageDescription

        let package = Package(
            name: "Sample",
            targets: [.target(name: "Sample")]
        )

        """.write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try """
        public struct Widget {
            public init() {}

            public func describe(_ value: String) -> Int {
                value.count
            }
        }

        """.write(
            to: root.appendingPathComponent("Sources/Sample/Widget.swift"),
            atomically: true,
            encoding: .utf8
        )
        try """
        public enum Maker {
            public static func make() -> Widget {
                Widget()
            }
        }

        """.write(
            to: root.appendingPathComponent("Sources/Sample/Maker.swift"),
            atomically: true,
            encoding: .utf8
        )
        return root
    }

    @Test func completesHoversAndResolvesDefinitions() async throws {
        let executablePath = Self.sourceKitPath
        try #require(!executablePath.isEmpty, "sourcekit-lsp is not installed")

        let root = try Self.makePackage()
        defer { try? FileManager.default.removeItem(at: root) }
        let widget = root.appendingPathComponent("Sources/Sample/Widget.swift")
        let maker = root.appendingPathComponent("Sources/Sample/Maker.swift")

        let client = try LanguageServerClient(
            executable: URL(fileURLWithPath: executablePath),
            arguments: [],
            rootURL: root,
            logURL: nil
        )
        try client.start(onDiagnostics: { _, _ in }, onExit: {})
        try await client.initialize(clientName: "QuillTests", capabilities: LanguageServerServiceTestCapabilities.client)

        let widgetText = """
        public struct Widget {
            public init() {}

            public func describe(_ value: String) -> Int {
                let text = "abc"
                text.
                return value.count
            }
        }

        """
        try await client.open(
            uri: widget.absoluteString,
            languageID: "swift",
            version: 1,
            text: widgetText
        )
        try await client.open(
            uri: maker.absoluteString,
            languageID: "swift",
            version: 1,
            text: try String(contentsOf: maker, encoding: .utf8)
        )

        let completion = try await client.completion(
            uri: widget.absoluteString,
            position: Position(line: 5, character: 13),
            triggerKind: .invoked,
            triggerCharacter: nil
        )
        #expect(completion.items.contains { $0.label.hasPrefix("count") })

        let hover = try await client.hover(
            uri: widget.absoluteString,
            position: Position(line: 4, character: 13)
        )
        #expect(hover != nil)
        let hoverText = Self.markdown(from: hover)
        #expect(!hoverText.isEmpty)

        var hassDefinitionPath = false
        for _ in 0..<20 {
            let definitions = try await client.definitions(
                uri: maker.absoluteString,
                position: Position(line: 2, character: 9)
            )
            if definitions.contains(where: { $0.targetUri.hasSuffix("Widget.swift") }) {
                hassDefinitionPath = true
                break
            }
            try await Task.sleep(for: .seconds(1))
        }
        #expect(hassDefinitionPath)

        await client.shutdown()
        client.stop()
    }

    private static func markdown(from hover: Hover?) -> String {
        guard let hover else { return "" }
        switch hover.contents {
        case .optionA(let marked):
            return marked.value
        case .optionB(let values):
            return values.map(\.value).joined(separator: "\n")
        case .optionC(let content):
            return content.value
        }
    }
}
