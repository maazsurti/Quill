import Foundation

struct NewProjectSources: Sendable {
    let configuration: NewProjectConfiguration

    func write(at root: URL) throws {
        let manager = FileManager.default
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        if configuration.template == .app {
            try write("App.swift", into: directory, contents: appSource)
            try write("ContentView.swift", into: directory, contents: contentViewSource)
            if configuration.storageResolved == .swiftData {
                try write("Item.swift", into: directory, contents: itemSource)
            }
        } else {
            try write("\(name).swift", into: directory, contents: frameworkSource)
        }

        try NewProjectAssetCatalog(configuration: configuration)
            .write(at: directory.appendingPathComponent("Assets.xcassets", isDirectory: true))

        if configuration.testingResolved != .none {
            try writeTests(at: root)
        }
    }

    private var name: String { configuration.name }

    private var appSource: String {
        switch configuration.storageResolved {
        case .none:
            #"""
            import SwiftUI

            @main
            struct \#(name)App: App {
                var body: some Scene {
                    WindowGroup {
                        ContentView()
                    }
                }
            }
            """#
        case .swiftData:
            #"""
            import SwiftData
            import SwiftUI

            @main
            struct \#(name)App: App {
                private let modelContainer: ModelContainer = {
                    let schema = Schema([Item.self])
                    let settings = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
                    do {
                        return try ModelContainer(for: schema, configurations: [settings])
                    } catch {
                        fatalError("The app could not open its data store: \(error)")
                    }
                }()

                var body: some Scene {
                    WindowGroup {
                        ContentView()
                    }
                    .modelContainer(modelContainer)
                }
            }
            """#
        }
    }

    private var contentViewSource: String {
        switch configuration.storageResolved {
        case .none:
            #"""
            import SwiftUI

            struct ContentView: View {
                var body: some View {
                    VStack(spacing: 12) {
                        Image(systemName: "globe")
                            .imageScale(.large)
                            .foregroundStyle(.tint)
                        Text("Hello, world!")
                    }
                    .padding()
                }
            }

            #Preview {
                ContentView()
            }
            """#
        case .swiftData:
            #"""
            import SwiftData
            import SwiftUI

            struct ContentView: View {
                @Environment(\.modelContext) private var modelContext
                @Query private var items: [Item]

                var body: some View {
                    NavigationStack {
                        List {
                            ForEach(items) { item in
                                NavigationLink {
                                    Text(item.timestamp, format: Date.FormatStyle(date: .numeric, time: .standard))
                                } label: {
                                    Text(item.timestamp, format: Date.FormatStyle(date: .numeric, time: .standard))
                                }
                            }
                            .onDelete(perform: deleteItems)
                        }
                        .toolbar {
                            ToolbarItem {
                                Button("Add Item", systemImage: "plus", action: addItem)
                            }
                        }
                    }
                }

                private func addItem() {
                    withAnimation {
                        modelContext.insert(Item(timestamp: Date()))
                    }
                }

                private func deleteItems(offsets: IndexSet) {
                    withAnimation {
                        for index in offsets {
                            modelContext.delete(items[index])
                        }
                    }
                }
            }

            #Preview {
                ContentView()
                    .modelContainer(for: Item.self, inMemory: true)
            }
            """#
        }
    }

    private var itemSource: String {
        #"""
        import Foundation
        import SwiftData

        @Model
        final class Item {
            var timestamp: Date

            init(timestamp: Date) {
                self.timestamp = timestamp
            }
        }
        """#
    }

    private var frameworkSource: String {
        #"""
        import Foundation

        public struct \#(name) {
            public init() {}
        }
        """#
    }

    private func writeTests(at root: URL) throws {
        let directory = root.appendingPathComponent("\(name)Tests", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write("\(name)Tests.swift", into: directory, contents: unitTestSource)

        if configuration.template == .app, configuration.platform.supportsUITests {
            let uiDirectory = root.appendingPathComponent("\(name)UITests", isDirectory: true)
            try FileManager.default.createDirectory(at: uiDirectory, withIntermediateDirectories: true)
            try write("\(name)UITests.swift", into: uiDirectory, contents: uiTestSource)
        }
    }

    private var unitTestSource: String {
        switch configuration.testingResolved {
        case .swiftTesting:
            #"""
            import Testing
            @testable import \#(name)

            struct \#(name)Tests {
                @Test func example() async throws {
                    _ = \#(name)App()
                }
            }
            """#
        case .xctest:
            #"""
            import XCTest
            @testable import \#(name)

            final class \#(name)Tests: XCTestCase {
                func testExample() throws {
                    _ = \#(name)App()
                }
            }
            """#
        case .none:
            ""
        }
    }

    private var uiTestSource: String {
        #"""
        import XCTest

        final class \#(name)UITests: XCTestCase {
            func testLaunch() throws {
                let app = XCUIApplication()
                app.launch()
            }
        }
        """#
    }

    private func write(_ file: String, into directory: URL, contents: String) throws {
        try Data(contents.utf8).write(to: directory.appendingPathComponent(file))
    }
}
