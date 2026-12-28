import Darwin
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var server: SliceServer?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = WaitingViewController()
        window.makeKeyAndVisible()
        self.window = window

        let server = SliceServer(port: 47321) { [weak self] request in
            self?.loadSlice(request) ?? SliceResponse(ok: false, error: "Host deallocated.")
        }
        server.start()
        self.server = server
    }

    private func loadSlice(_ request: SliceRequest) -> SliceResponse {
        let started = CFAbsoluteTimeGetCurrent()

        guard FileManager.default.fileExists(atPath: request.dylibPath) else {
            return SliceResponse(ok: false, error: "Dylib not found: \(request.dylibPath)")
        }

        let copyURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("slice-\(UUID().uuidString).dylib")
        do {
            try FileManager.default.copyItem(
                at: URL(fileURLWithPath: request.dylibPath),
                to: copyURL
            )
        } catch {
            return SliceResponse(ok: false, error: "Failed to copy dylib: \(error.localizedDescription)")
        }
        let afterCopy = CFAbsoluteTimeGetCurrent()

        guard let handle = dlopen(copyURL.path, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown dlopen error"
            return SliceResponse(ok: false, error: "dlopen failed: \(reason)")
        }
        _ = handle
        let afterDlopen = CFAbsoluteTimeGetCurrent()

        guard let resolved = resolveClass(named: request.className) else {
            return SliceResponse(
                ok: false,
                error: "Class '\(request.className)' not found. Ensure it inherits from UIViewController or UIView."
            )
        }

        let targetVC: UIViewController
        let kind: String

        if let vcType = resolved as? UIViewController.Type {
            targetVC = vcType.init()
            kind = "UIViewController"
        } else if let viewType = resolved as? UIView.Type {
            let wrapper = UIViewController()
            wrapper.view.backgroundColor = .systemBackground
            let sliceView = viewType.init(frame: .zero)
            sliceView.translatesAutoresizingMaskIntoConstraints = false
            wrapper.view.addSubview(sliceView)
            NSLayoutConstraint.activate([
                sliceView.leadingAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.leadingAnchor),
                sliceView.trailingAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.trailingAnchor),
                sliceView.topAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.topAnchor),
                sliceView.bottomAnchor.constraint(equalTo: wrapper.view.safeAreaLayoutGuide.bottomAnchor)
            ])
            targetVC = wrapper
            kind = "UIView"
        } else {
            return SliceResponse(
                ok: false,
                error: "Class '\(request.className)' is neither a UIViewController nor a UIView."
            )
        }
        let afterInit = CFAbsoluteTimeGetCurrent()

        let root: UIViewController = (request.wrapInNav == true)
            ? UINavigationController(rootViewController: targetVC)
            : targetVC

        window?.rootViewController = root
        window?.makeKeyAndVisible()
        let afterSwap = CFAbsoluteTimeGetCurrent()

        func ms(_ from: CFAbsoluteTime, _ to: CFAbsoluteTime) -> Double {
            ((to - from) * 10000).rounded() / 10
        }

        return SliceResponse(
            ok: true,
            className: NSStringFromClass(resolved),
            kind: kind,
            loadMs: ms(started, afterSwap),
            copyMs: ms(started, afterCopy),
            dlopenMs: ms(afterCopy, afterDlopen),
            initMs: ms(afterDlopen, afterInit),
            swapMs: ms(afterInit, afterSwap)
        )
    }

    private func resolveClass(named name: String) -> AnyClass? {
        if let cls = NSClassFromString(name) {
            return cls
        }
        if !name.contains("."), let cls = NSClassFromString("QuillSlice.\(name)") {
            return cls
        }
        return nil
    }
}

private final class WaitingViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let titleLabel = UILabel()
        titleLabel.text = "Quill Slice Host"
        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.textAlignment = .center

        let subtitleLabel = UILabel()
        subtitleLabel.text = "Listening on 127.0.0.1:47321\nRun ./Tools/QuillSlice/slice.sh load <file.swift>"
        subtitleLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0
        subtitleLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24)
        ])
    }
}

private struct SliceRequest: Decodable {
    let dylibPath: String
    let className: String
    let wrapInNav: Bool?
}

private struct SliceResponse: Encodable {
    let ok: Bool
    var className: String?
    var kind: String?
    var loadMs: Double?
    var copyMs: Double?
    var dlopenMs: Double?
    var initMs: Double?
    var swapMs: Double?
    var error: String?
}

private final class SliceServer {
    private let port: UInt16
    private let handler: (SliceRequest) -> SliceResponse
    private var listenFD: Int32 = -1

    init(port: UInt16, handler: @escaping (SliceRequest) -> SliceResponse) {
        self.port = port
        self.handler = handler
    }

    func start() {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            return
        }
        listenFD = fd

        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            self?.acceptLoop()
        }
    }

    private func acceptLoop() {
        while listenFD >= 0 {
            let clientFD = accept(listenFD, nil, nil)
            if clientFD < 0 { continue }
            defer { close(clientFD) }

            var clientTimeout = timeval(tv_sec: 2, tv_usec: 0)
            _ = setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &clientTimeout, socklen_t(MemoryLayout<timeval>.size))

            var buffer = [UInt8](repeating: 0, count: 65536)
            var data = Data()
            while !data.contains(0x0A) {
                let count = read(clientFD, &buffer, buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            guard !data.isEmpty else { continue }

            let line = data.split(separator: 0x0A, maxSplits: 1).first.map(Data.init) ?? data
            let response: SliceResponse
            do {
                let request = try JSONDecoder().decode(SliceRequest.self, from: line)
                response = DispatchQueue.main.sync { self.handler(request) }
            } catch {
                response = SliceResponse(ok: false, error: "Invalid request: \(error.localizedDescription)")
            }

            if var payload = try? JSONEncoder().encode(response) {
                payload.append(0x0A)
                payload.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    _ = write(clientFD, base, raw.count)
                }
            }
        }
    }
}
