import AppKit
import SwiftUI

struct DeviceMetrics: Sendable {
    let screenWidth: Double
    let screenHeight: Double
    let scale: Double
    let cornerRadius: Double
    let hasDynamicIsland: Bool
    let isLandscapeNative: Bool
    let hasHomeButton: Bool
    let idiom: String

    var screenWidthPoints: Double { screenWidth / max(scale, 1) }
    var screenHeightPoints: Double { screenHeight / max(scale, 1) }

    var screenCornerFraction: Double {
        guard screenWidthPoints > 0 else { return 0 }
        return cornerRadius / screenWidthPoints
    }

    var isHomeButtonPhone: Bool {
        idiom == "phone" && cornerRadius <= 0
    }
}

final class DeviceMetricsCache: @unchecked Sendable {
    static let shared = DeviceMetricsCache()

    private let lock = NSLock()
    private var cache: [String: DeviceMetrics?] = [:]

    func metrics(for deviceType: SimulatorDeviceType?) -> DeviceMetrics? {
        guard let deviceType, deviceType.bundlePath.isEmpty == false else { return nil }
        lock.lock()
        let cached = cache[deviceType.identifier]
        lock.unlock()
        if let cached {
            return cached
        }
        let value = Self.load(bundlePath: deviceType.bundlePath)
        lock.lock()
        cache[deviceType.identifier] = value
        lock.unlock()
        return value
    }

    func metrics(forIdentifier identifier: String) -> DeviceMetrics? {
        guard !identifier.isEmpty else { return nil }
        lock.lock()
        let cached = cache[identifier]
        lock.unlock()
        if let cached {
            return cached
        }
        let value = Self.bundlePath(forIdentifier: identifier).flatMap { Self.load(bundlePath: $0) }
        lock.lock()
        cache[identifier] = value
        lock.unlock()
        return value
    }

    private static func bundlePath(forIdentifier identifier: String) -> String? {
        let fm = FileManager.default
        let developerRoots = [
            "/Applications/Xcode.app/Contents/Developer",
            "/Library/Developer"
        ]
        var searchDirs = ["/Library/Developer/CoreSimulator/Profiles/DeviceTypes"]
        for root in developerRoots {
            for platform in ["iPhoneOS.platform", "WatchOS.platform", "AppleTVOS.platform", "XROS.platform"] {
                searchDirs.append("\(root)/Platforms/\(platform)/Library/Developer/CoreSimulator/Profiles/DeviceTypes")
            }
        }
        for dir in searchDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".simdevicetype") {
                let path = "\(dir)/\(item)"
                let infoURL = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
                guard let data = try? Data(contentsOf: infoURL),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let bundleID = plist["CFBundleIdentifier"] as? String,
                      bundleID == identifier
                else { continue }
                return path
            }
        }
        return nil
    }

    private static func load(bundlePath: String) -> DeviceMetrics? {
        let url = URL(fileURLWithPath: bundlePath)
            .appendingPathComponent("Contents/Resources/capabilities.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let root = plist as? [String: Any]
        else { return nil }
        let capabilities = (root["capabilities"] as? [String: Any]) ?? root
        guard let screen = capabilities["ScreenDimensionsCapability"] as? [String: Any],
              let width = number(screen["main-screen-width"]),
              let height = number(screen["main-screen-height"])
        else { return nil }
        return DeviceMetrics(
            screenWidth: width,
            screenHeight: height,
            scale: number(screen["main-screen-scale"]) ?? 1,
            cornerRadius: number(capabilities["DeviceCornerRadius"]) ?? 0,
            hasDynamicIsland: (capabilities["DeviceSupportsDynamicIsland"] as? Bool) ?? false,
            isLandscapeNative: (number(screen["main-screen-orientation"]) ?? 0) > 0.1,
            hasHomeButton: (number(capabilities["DeviceCornerRadius"]) ?? 0) <= 0,
            idiom: capabilities["idiom"] as? String ?? ""
        )
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        return nil
    }
}

struct DevicePreview: View {
    let deviceType: SimulatorDeviceType?
    let height: CGFloat

    var body: some View {
        if let geometry = Geometry(deviceType: deviceType, height: height) {
            DeviceBody(geometry: geometry)
                .frame(width: geometry.bodyWidth, height: geometry.bodyHeight)
        } else {
            Image(systemName: SimulatorCatalog.familySymbol(deviceType?.productFamily ?? ""))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.secondary)
                .frame(width: height * 0.6, height: height)
        }
    }

    struct Geometry {
        let bodyWidth: Double
        let bodyHeight: Double
        let bezelX: Double
        let bezelY: Double
        let screenWidth: Double
        let screenHeight: Double
        let screenRadius: Double
        let bodyRadius: Double
        let metrics: DeviceMetrics
        let family: String

        init?(deviceType: SimulatorDeviceType?, height: CGFloat) {
            guard let deviceType,
                  let metrics = DeviceMetricsCache.shared.metrics(for: deviceType),
                  metrics.screenWidthPoints > 0,
                  metrics.screenHeightPoints > 0
            else { return nil }

            self.metrics = metrics
            family = deviceType.productFamily
            let target = Double(height)

            var rawBezelX: Double
            var rawBezelY: Double
            var rawWidth: Double
            var rawHeight: Double
            switch metrics.idiom {
            case "pad":
                rawBezelX = 0.045 * metrics.screenWidthPoints
                rawBezelY = rawBezelX
                rawWidth = metrics.screenWidthPoints + rawBezelX * 2
                rawHeight = metrics.screenHeightPoints + rawBezelY * 2
            case "phone" where metrics.isHomeButtonPhone:
                rawBezelX = 0.025 * metrics.screenWidthPoints
                rawWidth = metrics.screenWidthPoints + rawBezelX * 2
                rawHeight = rawWidth / 0.49
                rawBezelY = (rawHeight - metrics.screenHeightPoints) / 2
            default:
                rawBezelX = 0.035 * metrics.screenWidthPoints
                rawBezelY = rawBezelX
                rawWidth = metrics.screenWidthPoints + rawBezelX * 2
                rawHeight = metrics.screenHeightPoints + rawBezelY * 2
            }

            let scale = target / rawHeight
            let width = (rawWidth * scale).rounded()
            bezelX = max((rawBezelX * scale).rounded(), 1)
            bezelY = max((rawBezelY * scale).rounded(), 1)
            bodyWidth = width
            bodyHeight = target.rounded()
            screenWidth = width - bezelX * 2
            screenHeight = bodyHeight - bezelY * 2
            screenRadius = metrics.screenCornerFraction * screenWidth
            bodyRadius = metrics.isHomeButtonPhone
                ? max(bodyWidth * 0.06, screenRadius + min(bezelX, bezelY))
                : screenRadius + min(bezelX, bezelY)
        }
    }
}

private struct DeviceBody: View {
    let geometry: DevicePreview.Geometry

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: geometry.bodyRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.primary.opacity(0.85),
                            Color.primary.opacity(0.7),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            GeometryReader { proxy in
                let width = proxy.size.width
                let height = proxy.size.height
                let screenRect = CGRect(
                    x: geometry.bezelX,
                    y: geometry.bezelY,
                    width: max(width - geometry.bezelX * 2, 1),
                    height: max(height - geometry.bezelY * 2, 1)
                )

                RoundedRectangle(cornerRadius: geometry.screenRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.accentColor.opacity(0.5),
                                Color.accentColor.opacity(0.2),
                                Color.accentColor.opacity(0.36),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: geometry.screenRadius, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5)
                    }
                    .frame(width: screenRect.width, height: screenRect.height)
                    .position(x: screenRect.midX, y: screenRect.midY)

                cutouts(in: screenRect)
                hardware(in: screenRect, width: width, height: height)
            }
        }
        .frame(width: geometry.bodyWidth, height: geometry.bodyHeight)
        .overlay {
            RoundedRectangle(cornerRadius: geometry.bodyRadius, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private func cutouts(in screen: CGRect) -> some View {
        if geometry.metrics.idiom == "phone" {
            if geometry.metrics.hasDynamicIsland {
                let islandWidth = screen.width * 0.34
                let islandHeight = max(screen.height * 0.032, 3)
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.94))
                    .overlay(alignment: .trailing) {
                        Circle()
                            .fill(Color.white.opacity(0.14))
                            .frame(width: max(islandHeight * 0.4, 1))
                            .padding(.trailing, islandHeight * 0.55)
                    }
                    .frame(width: islandWidth, height: islandHeight)
                    .position(
                        x: screen.midX,
                        y: screen.minY + screen.width * 0.028 + islandHeight / 2
                    )
            } else if geometry.metrics.isHomeButtonPhone == false {
                let notchWidth = screen.width * 0.56
                let notchHeight = max(screen.height * 0.037, 4)
                let fillet = max(screen.width * 0.05, 2)
                NotchShape(
                    width: notchWidth,
                    height: notchHeight,
                    fillet: fillet
                )
                .fill(Color.black.opacity(0.94))
                .frame(width: notchWidth + fillet * 2, height: notchHeight)
                .position(
                    x: screen.midX,
                    y: screen.minY + notchHeight / 2
                )
            }
        }
    }

    @ViewBuilder
    private func hardware(in screen: CGRect, width: CGFloat, height: CGFloat) -> some View {
        if geometry.metrics.idiom == "phone", geometry.metrics.isHomeButtonPhone {
            Circle()
                .fill(Color.primary.opacity(0.55))
                .overlay {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5)
                }
                .frame(width: width * 0.13, height: width * 0.13)
                .position(x: width / 2, y: height - geometry.bezelY / 2)

            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.5))
                .frame(width: width * 0.14, height: max(width * 0.012, 1))
                .position(x: width / 2, y: geometry.bezelY / 2)
        } else if geometry.metrics.idiom == "pad" {
            let dot = max(screen.width * 0.013, 2)
            Circle()
                .fill(Color.primary.opacity(0.6))
                .overlay {
                    Circle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: dot * 0.4, height: dot * 0.4)
                        .offset(x: -dot * 0.16, y: -dot * 0.16)
                }
                .frame(width: dot, height: dot)
                .position(x: width / 2, y: geometry.bezelY / 2)

            if geometry.metrics.hasHomeButton {
                Circle()
                    .fill(Color.primary.opacity(0.55))
                    .overlay {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5)
                    }
                    .frame(width: width * 0.07, height: width * 0.07)
                    .position(x: width / 2, y: height - geometry.bezelY / 2)
            }
        }
    }
}

private struct NotchShape: Shape {
    let width: Double
    let height: Double
    let fillet: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let left = (rect.width - width) / 2
        let right = left + width
        let bottom = height
        path.move(to: CGPoint(x: left - fillet, y: 0))
        path.addQuadCurve(
            to: CGPoint(x: left, y: fillet),
            control: CGPoint(x: left, y: 0)
        )
        path.addLine(to: CGPoint(x: left, y: bottom - height * 0.35))
        path.addQuadCurve(
            to: CGPoint(x: left + height * 0.35, y: bottom),
            control: CGPoint(x: left, y: bottom)
        )
        path.addLine(to: CGPoint(x: right - height * 0.35, y: bottom))
        path.addQuadCurve(
            to: CGPoint(x: right, y: bottom - height * 0.35),
            control: CGPoint(x: right, y: bottom)
        )
        path.addLine(to: CGPoint(x: right, y: fillet))
        path.addQuadCurve(
            to: CGPoint(x: right + fillet, y: 0),
            control: CGPoint(x: right, y: 0)
        )
        path.closeSubpath()
        return path
    }
}
