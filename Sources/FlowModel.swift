import SwiftUI
import Network
import SystemConfiguration

struct Preferences: Codable {
    var apps: [RouteApp] = []
    var port: UInt16 = 6789
}

final class FlowModel: ObservableObject {
    @Published private(set) var prefs = Preferences()
    @Published var selection: String?
    @Published private(set) var phase: Bridge.Phase = .idle
    @Published private(set) var meters: [String:Meter] = [:]
    @Published var notice: String?
    @Published var settings = false
    @Published private(set) var checking = false
    @Published private(set) var reachable: Bool?
    @Published private(set) var systemPort: Int?
    @Published var dragging = false

    private let bridge = Bridge()
    private var routes: [String:Relay] = [:]
    private var ports: [String:UInt16] = [:]
    private var timer: Timer?
    private var checkID = UUID()
    private var attempt: NWConnection?
    private var tick = 0
    private var exiting = false
    private var pending: DispatchWorkItem?
    private let stateKey = "profiles.v1"

    var selected: RouteApp? { prefs.apps.first { $0.id == selection } }
    var enabled: [RouteApp] { prefs.apps.filter { $0.enabled && $0.available } }
    var meter: Meter { selection.flatMap { meters[$0] } ?? Meter() }
    var endpoint: String { "127.0.0.1:\(prefs.port)" }
    var status: String {
        if prefs.apps.isEmpty { return "等待添加应用" }
        if phase == .ready && reachable == false { return "代理离线" }
        if enabled.isEmpty { return "全部已关闭" }
        return phase.label
    }

    init() {
        if let data = UserDefaults.standard.data(forKey:stateKey),
           let state = try? JSONDecoder().decode(Preferences.self,from:data) {
            if state.port != 0 { prefs.port = state.port }
            prefs.apps = state.apps.filter { item in
                guard let verified = try? RouteApp(item.url) else { return !FileManager.default.fileExists(atPath:item.path) }
                return verified.id == item.id && verified.path == item.path
            }
            selection = prefs.apps.first?.id
        }
        bridge.update = { [weak self] next in self?.phase = next }
        check()
        apply()
        timer = Timer.scheduledTimer(withTimeInterval:1, repeats:true) { [weak self] _ in
            self?.sample()
        }
    }

    func check() {
        if let settings = SCDynamicStoreCopyProxies(nil) as? [String:Any],
           settings["HTTPSEnable"] as? Int == 1,
           let port = settings["HTTPSPort"] as? Int {
            systemPort = port
        } else { systemPort = nil }
        let token = UUID()
        checkID = token
        attempt?.cancel()
        guard let port = NWEndpoint.Port(rawValue:prefs.port) else { return }
        checking = true
        let test = NWConnection(host:.ipv4(.loopback),port:port,using:.tcp)
        attempt = test
        let complete: (Bool) -> Void = { [weak self] ok in
            guard let self, self.checkID == token, let attempt = self.attempt else { return }
            self.reachable = ok
            self.checking = false
            attempt.cancel()
            self.attempt = nil
        }
        test.stateUpdateHandler = { state in
            switch state {
            case .ready: complete(true)
            case .failed, .waiting: complete(false)
            default: break
            }
        }
        test.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { complete(false) }
    }

    private func sample() {
        tick += 1
        if tick % 10 == 0 { check() }
        for (id,relay) in routes {
            relay.read { [weak self,weak relay] value in
                DispatchQueue.main.async {
                    guard let self, let relay, self.routes[id] === relay else { return }
                    self.meters[id] = value
                }
            }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(prefs) {
            UserDefaults.standard.set(data, forKey:stateKey)
        }
    }

    func pick() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "添加应用"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        var problems: [String] = []
        for url in urls {
            do {
                let app = try RouteApp(url)
                if let i = prefs.apps.firstIndex(where: { $0.id == app.id }) {
                    prefs.apps[i].path = app.path
                    prefs.apps[i].name = app.name
                    prefs.apps[i].enabled = true
                } else {
                    guard prefs.apps.count < 100 else { throw FlowError("最多可同时管理 100 个应用。") }
                    prefs.apps.append(app)
                }
                selection = app.id
            } catch { problems.append(error.localizedDescription) }
        }
        if let first = problems.first { notice = first }
        save()
        apply()
    }

    func remove(_ id: String) {
        prefs.apps.removeAll { $0.id == id }
        if selection == id { selection = prefs.apps.first?.id }
        routes.removeValue(forKey:id)?.stop()
        ports.removeValue(forKey:id)
        meters.removeValue(forKey:id)
        save()
        apply()
    }

    func setEnabled(_ id: String, _ value: Bool) {
        guard let i = prefs.apps.firstIndex(where: { $0.id == id }) else { return }
        prefs.apps[i].enabled = value
        save()
        apply()
    }

    func configure(port: UInt16) {
        guard port > 0, !ports.values.contains(port) else { notice = "端口无效或与本机转发端口冲突。"; return }
        prefs.port = port
        for app in prefs.apps { routes[app.id]?.update(upstream:port) }
        save()
        check()
        apply()
    }

    func disableAll() {
        for i in prefs.apps.indices { prefs.apps[i].enabled = false }
        save()
        apply()
    }

    func open(_ app: RouteApp) {
        NSWorkspace.shared.openApplication(at:app.url,configuration:.init()) { [weak self] _,err in
            guard let err else { return }
            DispatchQueue.main.async { self?.notice = err.localizedDescription }
        }
    }

    func retry() {
        check()
        apply()
    }

    func quitOtherController() {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier:"com.interceptsuite.ProxyBridge") {
            app.terminate()
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self] in self?.retry() }
    }

    private func apply() {
        guard !exiting else { return }
        pending?.cancel()
        let wanted = enabled
        for id in Array(routes.keys) where !wanted.contains(where: { $0.id == id }) {
            routes.removeValue(forKey:id)?.stop()
            ports.removeValue(forKey:id)
            if var snapshot = meters[id] {
                snapshot.active = 0
                for key in snapshot.destinations.keys { snapshot.destinations[key]?.active = 0 }
                snapshot.samples = Array(repeating:0,count:60)
                meters[id] = snapshot
            }
        }
        guard !wanted.isEmpty else { bridge.apply(nil); return }
        for app in wanted where routes[app.id] == nil {
            do {
                let relay = try Relay(upstream:prefs.port)
                meters[app.id] = Meter()
                routes[app.id] = relay
                relay.start { [weak self, weak relay] port in
                    DispatchQueue.main.async {
                        guard let self, let relay, self.routes[app.id] === relay else { return }
                        guard let port else {
                            self.routes.removeValue(forKey:app.id)?.stop()
                            self.ports.removeValue(forKey:app.id)
                            self.phase = .error("本机端口打开失败，请重试。")
                            return
                        }
                        self.ports[app.id] = port
                        self.apply()
                    }
                }
            } catch {
                phase = .error("无法建立本机转发端口。")
                return
            }
        }
        guard wanted.allSatisfy({ ports[$0.id] != nil }) else {
            phase = .starting
            return
        }
        let next = DispatchWorkItem { [weak self] in
            guard let self, !self.exiting else { return }
            let listeners = wanted.compactMap { app -> ListenerInfo? in
                guard let relay = self.routes[app.id], let port = self.ports[app.id] else { return nil }
                return ListenerInfo(app:app,port:port,password:relay.password)
            }
            guard listeners.count == wanted.count else { return }
            do {
                let profile = try BridgeProfile(routes:listeners)
                self.bridge.apply(profile)
            } catch { self.phase = .error("代理规则生成失败。") }
        }
        pending = next
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:next)
    }

    func shutdown(_ completion: @escaping () -> Void) {
        exiting = true
        pending?.cancel()
        timer?.invalidate()
        attempt?.cancel()
        bridge.shutdown {
            for route in self.routes.values { route.stop() }
            completion()
        }
    }
}
