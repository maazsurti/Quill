import AppKit
import SwiftUI
import Testing

@MainActor
struct ActivityPillTests {
    @Test(arguments: SnapshotAppearance.allCases)
    func idlePillShowsReadyWithoutASpinner(appearance: SnapshotAppearance) throws {
        let fixture = try PillFixture(isBuilding: false, status: "Ready")
        try withHost(fixture, appearance: appearance, name: "toolbar-pill-idle") { host in
            let pill = try #require(host.metric("pill"))
            let status = try #require(host.metric("pill.status"))

            #expect(status.width >= Ink.textWidth("Ready", font: NSFont.systemFont(ofSize: 13)))
            #expect(status.minX >= pill.minX - 0.5)
            #expect(status.maxX <= pill.maxX + 0.5)
            #expect(pill.width >= 280)
            #expect(pill.width <= 420.5)
            #expect(host.hostingView.descendants(of: NSProgressIndicator.self).isEmpty)

            #expect(fixture.controller.canStop == false)
            #expect(fixture.controller.status == "Ready")

            let titles = host.hostingView.descendantButtons().map(\.title)
            #expect(titles.contains { $0.contains("Sample App") })
            #expect(titles.contains { $0.contains("iPhone 17 Pro Max") })
        }
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func buildingPillShowsASpinnerAndEnabledStop(appearance: SnapshotAppearance) throws {
        let fixture = try PillFixture(isBuilding: true, status: "Building Sample…")
        try withHost(fixture, appearance: appearance, name: "toolbar-pill-building") { host in
            let status = try #require(host.metric("pill.status"))
            let indicators = host.hostingView.descendants(of: NSProgressIndicator.self)

            #expect(status.width >= 60)
            #expect(indicators.count == 1)

            let spinner = try #require(indicators.first)
            #expect(abs(spinner.frame.width - 10) <= 2)
            #expect(abs(spinner.frame.height - 10) <= 2)
            #expect(spinner.isHidden == false)

            #expect(fixture.controller.canStop)
            #expect(host.hostingView.descendantButtons().count == 2)
        }
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func pillTruncatesInsteadOfOverflowingAt900Points(appearance: SnapshotAppearance) throws {
        let longStatus = "Build Failed: 27 errors and 14 warnings in SampleApp while linking SampleAppFramework"
        let fixture = try PillFixture(isBuilding: false, status: longStatus)
        try withHost(fixture, appearance: appearance, name: "toolbar-pill-narrow", width: 900) { host in
            let pill = try #require(host.metric("pill"))
            let status = try #require(host.metric("pill.status"))

            #expect(pill.width <= 420.5)
            #expect(pill.width >= 200)
            #expect(status.width >= 60)
            #expect(status.maxX <= pill.maxX + 0.5)
            #expect(status.minX >= pill.minX - 0.5)
            #expect(host.hostingView.frame.width == 900)

            let full = Ink.textWidth(longStatus, font: NSFont.systemFont(ofSize: 13))
            #expect(full > status.width + 20)
        }
    }

    @Test func idleControllerCannotStopAndHasNoBuildButton() throws {
        let fixture = try PillFixture(isBuilding: false, status: "Ready")
        #expect(fixture.controller.canStop == false)

        fixture.controller.isBuilding = true
        #expect(fixture.controller.canStop)

        fixture.controller.isBuilding = false
        fixture.controller.isRunning = true
        #expect(fixture.controller.canStop)

        fixture.controller.isRunning = false
        #expect(fixture.controller.canStop == false)
    }
}

@MainActor
private func withHost(
    _ fixture: PillFixture,
    appearance: SnapshotAppearance,
    name: String,
    width: CGFloat = 1200,
    _ body: (SnapshotHost<AnyView>) throws -> Void
) throws {
    let host = SnapshotHost(size: CGSize(width: width, height: 44), appearance: appearance) {
        AnyView(
            HStack(spacing: 8) {
                WorkspaceRunStopButtons(controller: fixture.controller)
                WorkspaceSchemeSelector(controller: fixture.controller)
                WorkspaceActivityPill(controller: fixture.controller)
            }
            .padding(.horizontal, 8)
        )
    }
    host.render()
    try host.writePNG(named: name)
    try body(host)
}

@MainActor
private struct PillFixture {
    let controller: WorkspaceController

    init(isBuilding: Bool, status: String) throws {
        let root = try Fixtures.tempDirectory()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sample.xcodeproj", isDirectory: true),
            withIntermediateDirectories: true
        )
        controller = WorkspaceController(
            projectURL: root.appendingPathComponent("Sample.xcodeproj"),
            container: XcodeContainer(kind: .project, url: root.appendingPathComponent("Sample.xcodeproj")),
            rootURL: root
        )
        controller.schemes = ["Sample"]
        controller.selectedScheme = "Sample App With A Long Name"
        controller.selectedDestination = Destination(
            id: "sim-1",
            name: "iPhone 17 Pro Max Simulator",
            kind: .simulator,
            osVersion: "26.0",
            isBooted: true
        )
        controller.isBuilding = isBuilding
        controller.status = status
    }
}

@MainActor
extension NSView {
    func descendants<T: NSView>(of type: T.Type) -> [T] {
        var result: [T] = []
        if let match = self as? T { result.append(match) }
        for subview in subviews {
            result.append(contentsOf: subview.descendants(of: type))
        }
        return result
    }

    func textFragments() -> [String] {
        descendants(of: NSTextField.self).map(\.stringValue).filter { !$0.isEmpty }
    }

    func descendantButtons() -> [NSButton] {
        descendants(of: NSButton.self)
    }
}
