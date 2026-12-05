import Foundation
import Testing

struct DestinationParserTests {
    private let output = """
    Command line invocation:
        /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -showdestinations -project Sample.xcodeproj -scheme Sample



    \tDestinations compatible with the "Sample" scheme:
    \t\t{ platform:macOS, arch:arm64, variant:Designed for [iPad,iPhone], id:00008132-000145983405801C, name:My Mac }
    \t\t{ platform:iOS, id:dvtdevice-DVTiPhonePlaceholder-iphoneos:placeholder, name:Any iOS Device }
    \t\t{ platform:iOS Simulator, id:dvtdevice-DVTiOSDeviceSimulatorPlaceholder-iphonesimulator:placeholder, name:Any iOS Simulator Device }
    \t\t{ platform:iOS Simulator, arch:arm64, id:84347C76-4165-4A10-B77A-3630F934A0D0, OS:27.0, name:iPhone 16, QA }
    \t\t{ platform:iOS Simulator, arch:arm64, id:43FA1C18-D0D3-4F12-9EBF-E86BE5639483, OS:27.2, name:iPhone 18 Pro }
    \t\t{ platform:iOS Simulator, arch:arm64, id:9FAB3C5D-63AD-4D25-AFF4-09226331D65B, OS:27.2, name:iPhone Air, QA }

    \tDestinations incompatible with the "Sample" scheme:
    \t\t{ platform:macOS, arch:arm64e, id:00008132-000145983405801C, name:My Mac, error:My Mac’s macOS platform doesn’t match Sample.app’s supported platforms. }
    \t\t{ platform:iOS, id:dvtdevice-DVTiPhonePlaceholder-iphoneos:placeholder, name:Any iOS Device, error:iOS 27.2 is not installed. }
    """

    @Test func parsesOnlyRunnableSimulatorsFromRealOutput() {
        let destinations = DestinationParser.parse(output)

        #expect(destinations.count == 3)
        #expect(destinations.allSatisfy { $0.kind == .simulator })
        #expect(destinations.contains { $0.name == "My Mac" } == false)
        #expect(destinations.contains { $0.name.hasPrefix("Any ") } == false)
    }

    @Test func keepsCommasInsideNames() throws {
        let destinations = DestinationParser.parse(output)
        let renamed = try #require(destinations.first { $0.osVersion == "27.0" })

        #expect(renamed.name == "iPhone 16, QA")
        #expect(renamed.id == "84347C76-4165-4A10-B77A-3630F934A0D0")
    }

    @Test func ordersNewestOperatingSystemFirstThenName() {
        #expect(
            DestinationParser.parse(output).map(\.name)
                == ["iPhone 18 Pro", "iPhone Air, QA", "iPhone 16, QA"]
        )
    }

    @Test func marksOnlyBootedSimulators() throws {
        let booted = "43FA1C18-D0D3-4F12-9EBF-E86BE5639483"
        let destinations = DestinationParser.parse(output, booted: [booted])

        let running = try #require(destinations.first { $0.name == "iPhone 18 Pro" })
        let idle = try #require(destinations.first { $0.name == "iPhone 16, QA" })

        #expect(running.isBooted)
        #expect(idle.isBooted == false)
    }

    @Test func parsesLegacyHeadersAndPhysicalDevices() {
        let legacy = """
        Available destinations for the "App" scheme:
        \t\t{ platform:iOS, arch:arm64, id:00008150-001D79381EF8401C, name:Ivan’s iPhone, Pro }
        \t\t{ platform:iOS Simulator, arch:arm64, id:B75A3EA1-E19A-4A91-843F-2B53A651B741, OS:17.5, name:iPad (10th generation) }

        Ineligible destinations for the "App" scheme:
        \t\t{ platform:visionOS, id:dvtdevice-xros:placeholder, name:Any visionOS Device, error:visionOS 26.5 is not installed. }
        """

        let destinations = DestinationParser.parse(legacy)

        #expect(destinations.map(\.name) == ["Ivan’s iPhone, Pro", "iPad (10th generation)"])
        #expect(destinations[0].kind == .device)
        #expect(destinations[0].isBooted)
        #expect(destinations[1].kind == .simulator)
    }

    @Test func ignoresOutputWithoutADestinationList() {
        #expect(DestinationParser.parse("xcodebuild: error: The project does not exist.").isEmpty)
    }

    @Test func macOSSchemeGetsMyMacOnlyWhenNoDestinationIsListed() {
        let seeded = DestinationService.seeded([], isMacOS: true)
        #expect(seeded.count == 1)
        #expect(seeded.first?.name == "My Mac")
        #expect(seeded.first?.kind == .macOS)

        #expect(DestinationService.seeded([], isMacOS: false).isEmpty)

        let simulator = Destination(
            id: "sim-1",
            name: "iPhone 18 Pro",
            kind: .simulator,
            osVersion: "27.2",
            isBooted: false
        )
        #expect(DestinationService.seeded([simulator], isMacOS: false).map(\.id) == ["sim-1"])

        let mac = Destination(
            id: "mac-1",
            name: "My Mac",
            kind: .macOS,
            platform: .macOS,
            osVersion: "",
            isBooted: true
        )
        #expect(DestinationService.seeded([mac], isMacOS: true).map(\.id) == ["mac-1"])
    }
}
