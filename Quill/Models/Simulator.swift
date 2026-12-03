import Foundation

public struct SimulatorDeviceType: Identifiable, Hashable, Sendable {
    public let identifier: String
    public let name: String
    public let productFamily: String
    public let bundlePath: String

    public var id: String { identifier }

    public init(identifier: String, name: String, productFamily: String, bundlePath: String) {
        self.identifier = identifier
        self.name = name
        self.productFamily = productFamily
        self.bundlePath = bundlePath
    }
}

public struct SimulatorRuntime: Identifiable, Hashable, Sendable {
    public let identifier: String
    public let name: String
    public let version: String
    public let buildVersion: String
    public let platform: String
    public let isAvailable: Bool
    public let supportedDeviceTypes: [String]

    public var id: String { identifier }

    public init(
        identifier: String,
        name: String,
        version: String,
        buildVersion: String,
        platform: String,
        isAvailable: Bool,
        supportedDeviceTypes: [String]
    ) {
        self.identifier = identifier
        self.name = name
        self.version = version
        self.buildVersion = buildVersion
        self.platform = platform
        self.isAvailable = isAvailable
        self.supportedDeviceTypes = supportedDeviceTypes
    }

    public var versionLabel: String {
        buildVersion.isEmpty ? name : "\(name) (\(buildVersion))"
    }
}

public struct Simulator: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let state: String
    public let deviceTypeIdentifier: String
    public let runtimeIdentifier: String
    public let dataPath: String
    public let isAvailable: Bool

    public init(
        id: String,
        name: String,
        state: String,
        deviceTypeIdentifier: String,
        runtimeIdentifier: String,
        dataPath: String,
        isAvailable: Bool
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.deviceTypeIdentifier = deviceTypeIdentifier
        self.runtimeIdentifier = runtimeIdentifier
        self.dataPath = dataPath
        self.isAvailable = isAvailable
    }

    public var isBooted: Bool {
        state.lowercased() == "booted"
    }

    public var stateLabel: String {
        isBooted ? "Booted" : "Shut Down"
    }
}

public struct SimulatorGroup: Identifiable, Hashable, Sendable {
    public let runtime: SimulatorRuntime
    public let simulators: [Simulator]

    public var id: String { runtime.identifier }
}

public struct SimulatorCatalog: Sendable {
    public let devices: [Simulator]
    public let deviceTypes: [SimulatorDeviceType]
    public let runtimes: [SimulatorRuntime]

    public init(devices: [Simulator], deviceTypes: [SimulatorDeviceType], runtimes: [SimulatorRuntime]) {
        self.devices = devices
        self.deviceTypes = deviceTypes
        self.runtimes = runtimes
    }

    public var availableIOSRuntimes: [SimulatorRuntime] {
        runtimes(for: "iOS")
    }

    public var platforms: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for runtime in runtimes.sorted(by: { $0.version.compare($1.version, options: .numeric) == .orderedDescending }) {
            guard runtime.isAvailable, runtime.platform.isEmpty == false else { continue }
            if seen.insert(runtime.platform).inserted {
                result.append(runtime.platform)
            }
        }
        if result.contains("iOS") {
            result.removeAll { $0 == "iOS" }
            result.insert("iOS", at: 0)
        }
        return result
    }

    public func runtimes(for platform: String) -> [SimulatorRuntime] {
        runtimes
            .filter { $0.isAvailable && $0.platform == platform }
            .sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
    }

    public var groups: [SimulatorGroup] {
        availableIOSRuntimes.compactMap { runtime in
            let entries = devices
                .filter { $0.runtimeIdentifier == runtime.identifier && $0.isAvailable }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard !entries.isEmpty else { return nil }
            return SimulatorGroup(runtime: runtime, simulators: entries)
        }
    }

    public func deviceType(for simulator: Simulator) -> SimulatorDeviceType? {
        deviceTypes.first { $0.identifier == simulator.deviceTypeIdentifier }
    }

    public func runtime(for simulator: Simulator) -> SimulatorRuntime? {
        runtimes.first { $0.identifier == simulator.runtimeIdentifier }
    }

    public func deviceTypes(for runtime: SimulatorRuntime) -> [SimulatorDeviceType] {
        let order = Dictionary(
            uniqueKeysWithValues: runtime.supportedDeviceTypes.enumerated().map { ($1, $0) }
        )
        return deviceTypes
            .filter { order[$0.identifier] != nil }
            .sorted { lhs, rhs in
                let left = Self.familyRank(lhs.productFamily)
                let right = Self.familyRank(rhs.productFamily)
                if left != right { return left < right }
                return (order[lhs.identifier] ?? 0) < (order[rhs.identifier] ?? 0)
            }
    }

    public func deviceTypes(for platform: String) -> [SimulatorDeviceType] {
        guard let newest = runtimes(for: platform).first else { return [] }
        return deviceTypes(for: newest)
    }

    public func families(for platform: String) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for deviceType in deviceTypes(for: platform) {
            let family = deviceType.productFamily
            guard family.isEmpty == false else { continue }
            if seen.insert(family).inserted {
                result.append(family)
            }
        }
        return result
    }

    public func runtimes(forDeviceType identifier: String, platform: String) -> [SimulatorRuntime] {
        runtimes(for: platform).filter { $0.supportedDeviceTypes.contains(identifier) }
    }

    public static func familyTitle(_ family: String) -> String {
        switch family {
        case "iPhone": "iPhone"
        case "iPad": "iPad"
        case "Apple Watch", "Watch": "Apple Watch"
        case "Apple TV", "TV": "Apple TV"
        case "Apple Vision", "Vision": "Apple Vision"
        default: family
        }
    }

    public static func familySymbol(_ family: String) -> String {
        switch family {
        case "iPad": "ipad"
        case "Apple Watch", "Watch": "applewatch"
        case "Apple TV", "TV": "appletv"
        case "Apple Vision", "Vision": "visionpro"
        default: "iphone"
        }
    }

    private static func familyRank(_ family: String) -> Int {
        switch family {
        case "iPhone": 0
        case "iPad": 1
        case "Apple Watch", "Watch": 2
        case "Apple TV", "TV": 3
        case "Apple Vision", "Vision": 4
        default: 5
        }
    }
}
