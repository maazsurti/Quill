import Foundation

struct NewProjectSources: Sendable {
    let configuration: NewProjectConfiguration

    func write(at root: URL) throws {
        let manager = FileManager.default
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        if configuration.template == .app {
            switch configuration.interfaceResolved {
            case .swiftUI:
                try write("App.swift", into: directory, contents: appSource)
                try write("ContentView.swift", into: directory, contents: contentViewSource)
            case .uiKit:
                try write("AppDelegate.swift", into: directory, contents: appDelegateSource)
                try write("SceneDelegate.swift", into: directory, contents: sceneDelegateSource)
                try write("ViewController.swift", into: directory, contents: viewControllerSource)
                try write("Info.plist", into: directory, contents: infoPlistSource)
            }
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

    private var backgroundColor: String {
        configuration.platform == .tvOS ? "black" : "systemBackground"
    }

    private var appDelegateSource: String {
        #"""
        import UIKit

        @main
        @MainActor
        final class AppDelegate: UIResponder, UIApplicationDelegate {
            func application(
                _ application: UIApplication,
                configurationForConnecting connectingSceneSession: UISceneSession,
                options: UIScene.ConnectionOptions
            ) -> UISceneConfiguration {
                let configuration = UISceneConfiguration(
                    name: "Default Configuration",
                    sessionRole: connectingSceneSession.role
                )
                configuration.delegateClass = SceneDelegate.self
                return configuration
            }
        }
        """#
    }

    private var sceneDelegateSource: String {
        if configuration.storageResolved == .swiftData {
            #"""
            import SwiftData
            import UIKit

            @MainActor
            final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
                var window: UIWindow?

                private let modelContainer: ModelContainer = {
                    let schema = Schema([Item.self])
                    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
                    do {
                        return try ModelContainer(for: schema, configurations: [configuration])
                    } catch {
                        fatalError("The app could not open its data store: \(error)")
                    }
                }()

                func scene(
                    _ scene: UIScene,
                    willConnectTo session: UISceneSession,
                    options connectionOptions: UIScene.ConnectionOptions
                ) {
                    guard let windowScene = scene as? UIWindowScene else { return }
                    let window = UIWindow(windowScene: windowScene)
                    let viewController = ViewController(modelContext: modelContainer.mainContext)
                    window.rootViewController = UINavigationController(rootViewController: viewController)
                    self.window = window
                    window.makeKeyAndVisible()
                }
            }
            """#
        } else {
            #"""
            import UIKit

            @MainActor
            final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
                var window: UIWindow?

                func scene(
                    _ scene: UIScene,
                    willConnectTo session: UISceneSession,
                    options connectionOptions: UIScene.ConnectionOptions
                ) {
                    guard let windowScene = scene as? UIWindowScene else { return }
                    let window = UIWindow(windowScene: windowScene)
                    window.rootViewController = ViewController()
                    self.window = window
                    window.makeKeyAndVisible()
                }
            }
            """#
        }
    }

    private var viewControllerSource: String {
        if configuration.storageResolved == .swiftData {
            if configuration.platform == .tvOS {
                return tvOSSwiftDataViewControllerSource
            }
            return #"""
            import SwiftData
            import UIKit

            @MainActor
            final class ViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
                private let modelContext: ModelContext
                private var items: [Item] = []
                private let tableView = UITableView(frame: .zero, style: .insetGrouped)

                init(modelContext: ModelContext) {
                    self.modelContext = modelContext
                    super.init(nibName: nil, bundle: nil)
                }

                required init?(coder: NSCoder) {
                    fatalError("init(coder:) has not been implemented")
                }

                override func viewDidLoad() {
                    super.viewDidLoad()
                    title = "Items"
                    view.backgroundColor = .\#(backgroundColor)
                    navigationItem.rightBarButtonItem = UIBarButtonItem(
                        barButtonSystemItem: .add,
                        target: self,
                        action: #selector(addItem)
                    )
                    tableView.dataSource = self
                    tableView.delegate = self
                    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "ItemCell")
                    tableView.translatesAutoresizingMaskIntoConstraints = false
                    view.addSubview(tableView)
                    NSLayoutConstraint.activate([
                        tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                        tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                        tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                        tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                    ])
                    fetchItems()
                }

                private func fetchItems() {
                    let descriptor = FetchDescriptor<Item>(sortBy: [SortDescriptor(\.timestamp)])
                    items = (try? modelContext.fetch(descriptor)) ?? []
                    tableView.reloadData()
                }

                @objc private func addItem() {
                    modelContext.insert(Item(timestamp: Date()))
                    try? modelContext.save()
                    fetchItems()
                }

                func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
                    items.count
                }

                func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
                    let cell = tableView.dequeueReusableCell(withIdentifier: "ItemCell", for: indexPath)
                    cell.textLabel?.text = items[indexPath.row].timestamp.formatted()
                    return cell
                }

                func tableView(
                    _ tableView: UITableView,
                    commit editingStyle: UITableViewCell.EditingStyle,
                    forRowAt indexPath: IndexPath
                ) {
                    guard editingStyle == .delete else { return }
                    modelContext.delete(items[indexPath.row])
                    try? modelContext.save()
                    fetchItems()
                }
            }
            """#
        } else {
            return #"""
            import UIKit

            @MainActor
            final class ViewController: UIViewController {
                private let label: UILabel = {
                    let label = UILabel()
                    label.translatesAutoresizingMaskIntoConstraints = false
                    label.text = "Hello, world!"
                    label.textAlignment = .center
                    return label
                }()

                override func viewDidLoad() {
                    super.viewDidLoad()
                    view.backgroundColor = .\#(backgroundColor)
                    view.addSubview(label)
                    NSLayoutConstraint.activate([
                        label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                        label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                    ])
                }
            }
            """#
        }
    }

    private var tvOSSwiftDataViewControllerSource: String {
        #"""
        import SwiftData
        import UIKit

        @MainActor
        final class ViewController: UIViewController, UITableViewDataSource {
            private let modelContext: ModelContext
            private var items: [Item] = []
            private let tableView = UITableView(frame: .zero, style: .grouped)

            init(modelContext: ModelContext) {
                self.modelContext = modelContext
                super.init(nibName: nil, bundle: nil)
            }

            required init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }

            override func viewDidLoad() {
                super.viewDidLoad()
                title = "Items"
                view.backgroundColor = .\#(backgroundColor)
                navigationItem.rightBarButtonItem = UIBarButtonItem(
                    barButtonSystemItem: .add,
                    target: self,
                    action: #selector(addItem)
                )
                tableView.dataSource = self
                tableView.register(UITableViewCell.self, forCellReuseIdentifier: "ItemCell")
                tableView.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(tableView)
                NSLayoutConstraint.activate([
                    tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                    tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                    tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                    tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                ])
                fetchItems()
            }

            private func fetchItems() {
                let descriptor = FetchDescriptor<Item>(sortBy: [SortDescriptor(\.timestamp)])
                items = (try? modelContext.fetch(descriptor)) ?? []
                tableView.reloadData()
            }

            @objc private func addItem() {
                modelContext.insert(Item(timestamp: Date()))
                try? modelContext.save()
                fetchItems()
            }

            func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
                items.count
            }

            func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
                let cell = tableView.dequeueReusableCell(withIdentifier: "ItemCell", for: indexPath)
                cell.textLabel?.text = items[indexPath.row].timestamp.formatted()
                return cell
            }
        }
        """#
    }
    private var infoPlistSource: String {
        #"""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        	<key>UIApplicationSceneManifest</key>
        	<dict>
        		<key>UIApplicationSupportsMultipleScenes</key>
        		<false/>
        		<key>UISceneConfigurations</key>
        		<dict>
        			<key>UIWindowSceneSessionRoleApplication</key>
        			<array>
        				<dict>
        					<key>UISceneConfigurationName</key>
        					<string>Default Configuration</string>
        					<key>UISceneDelegateClassName</key>
        					<string>$(PRODUCT_MODULE_NAME).SceneDelegate</string>
        				</dict>
        			</array>
        		</dict>
        	</dict>
        	<key>UILaunchScreen</key>
        	<dict/>
        </dict>
        </plist>
        """#
    }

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
        if configuration.interfaceResolved == .uiKit {
            switch configuration.testingResolved {
            case .swiftTesting:
                #"""
                import Testing
                @testable import \#(name)

                struct \#(name)Tests {
                    @Test @MainActor func example() async throws {
                        _ = ViewController()
                    }
                }
                """#
            case .xctest:
                #"""
                import XCTest
                @testable import \#(name)

                @MainActor
                final class \#(name)Tests: XCTestCase {
                    func testExample() throws {
                        _ = ViewController()
                    }
                }
                """#
            case .none:
                ""
            }
        } else {
            switch configuration.testingResolved {
            case .swiftTesting:
                #"""
                import Testing
                @testable import \#(name)

                struct \#(name)Tests {
                    @Test func example() async throws {
                        \#(name)()
                    }
                }
                """#
            case .xctest:
                #"""
                import XCTest
                @testable import \#(name)

                final class \#(name)Tests: XCTestCase {
                    func testExample() throws {
                        _ = \#(name)()
                    }
                }
                """#
            case .none:
                ""
            }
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
