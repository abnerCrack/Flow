import AppKit
import Foundation

struct RouteApp: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    var path: String
    var enabled = true

    var url: URL { URL(fileURLWithPath: path) }
    var available: Bool { Bundle(url: url)?.bundleIdentifier == id && FileManager.default.fileExists(atPath: path) }

    init(_ url: URL) throws {
        let appURL = url.resolvingSymlinksInPath()
        guard appURL.pathExtension.lowercased() == "app", let bundle = Bundle(url: appURL),
              let identifier = bundle.bundleIdentifier, bundle.executableURL != nil,
              identifier.range(of: #"^[a-zA-Z0-9._-]+$"#, options: .regularExpression) != nil else {
            throw FlowError("请选择带有应用标识的 macOS App。")
        }
        let excluded = ["local.liuxiang.Flow", "com.interceptsuite.ProxyBridge",
                        "dev.orbstack.OrbStack", "dev.kdrag0n.MacVirt", "com.numblefingers.ninja.desktop", "folie.omnininja.mac"]
        guard !excluded.contains(where: { $0.caseInsensitiveCompare(identifier) == .orderedSame }), !["DIRECT", "BLOCK", "PROXY", "DEFAULT"].contains(identifier.uppercased()), !["OrbStack.app", "NinjaDesktop.app"].contains(appURL.lastPathComponent) else {
            throw FlowError("此应用参与提供网络连接，代理它可能造成回环。")
        }
        id = identifier
        self.path = appURL.path
        name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
    }

    var matches: String {
        // ProxyBridge uses semicolons, commas and wildcards in its application lists.
        let unsafe = CharacterSet(charactersIn: ",;*?").union(.controlCharacters)
        return path.rangeOfCharacter(from: unsafe) == nil ? id + "; " + path + "/*" : id
    }
}

struct FlowError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ListenerInfo {
    let app: RouteApp
    let port: UInt16
    let password: String
}

struct BridgeProfile: Equatable {
    var data: Data
    var count: Int
    init(routes: [ListenerInfo]) throws {
        var proxies = [[String:Any]]()
        var rules = [[String:Any]]()
        for route in routes {
            let app = route.app
            proxies.append(["id":app.id, "name":app.id, "type":"http", "host":"127.0.0.1",
                            "port":Int(route.port), "username":"flow", "password":route.password,
                            "sendDomain":false])
            let tcp: [String:Any] = ["processNames":app.matches, "protocol":"TCP", "targetHosts":"*",
                                    "targetPorts":"*", "action":app.id, "includeLocalhost":false, "enabled":true]
            // Only public TCP from explicitly selected apps belongs to us.
            var local = tcp
            local["targetHosts"] = [
                "10.0.0.0-10.255.255.255", "172.16.0.0-172.31.255.255", "192.168.*.*",
                "169.254.*.*", "100.64.0.0-100.127.255.255", "0.0.0.0",
                "fc00::-fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
                "fe80::-febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff"
            ].joined(separator: ";")
            local["action"] = "DIRECT"
            rules.append(local)
            rules.append(tcp)
        }
        count = rules.count
        data = try JSONSerialization.data(withJSONObject: ["name":"Flow","dnsEnabled":false,
                                            "proxyConfigs":proxies,"proxyRules":rules], options:.sortedKeys)
    }
}

// Only run the installed signed system extension's controller. Profiles travel
// over stdin. Never put the per-launch loopback secrets on disk or in argv.
final class Bridge {
    static let binary = "/Applications/ProxyBridge.app/Contents/MacOS/ProxyBridge"
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: binary) }
    private var child: Process?
    private var current: BridgeProfile?
    private var desired: BridgeProfile?
    private var stopping = false
    private var failed = false
    private var onExit: (() -> Void)?
    var update: ((Phase) -> Void)?

    enum Phase: Equatable {
        case idle, starting, approval, applying, ready, error(String)
        var label: String {
            switch self {
            case .idle: return "已暂停"
            case .starting: return "连接网络扩展"
            case .approval: return "等待系统授权"
            case .applying: return "正在应用规则"
            case .ready: return "规则生效"
            case .error: return "需要处理"
            }
        }
    }

    func apply(_ profile: BridgeProfile?) {
        desired = profile
        if let child {
            if !stopping && current != desired {
                stopping = true
                update?(.applying)
                if child.isRunning { child.terminate() }
            }
        } else {
            launch()
        }
    }

    private func launch() {
        guard let desired else { update?(.idle); return }
        guard Self.installed else { update?(.error("请先安装 ProxyBridge 4.3 或更新版本。")); return }
        let proc = Process()
        let input = Pipe(), output = Pipe()
        proc.executableURL = URL(fileURLWithPath: Self.binary)
        proc.arguments = ["--cli", "--profile", "-", "--verbose", "0"]
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = output
        failed = false
        update?(.starting)
        do {
            try proc.run()
        } catch {
            update?(.error("网络扩展控制器未能启动。请检查 ProxyBridge 的安装。"))
            return
        }
        current = desired
        child = proc
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let data = output.fileHandleForReading.availableData
                if data.isEmpty { break }
                buffer.append(data)
                while let n = buffer.firstIndex(of:10) {
                    let line = String(decoding: buffer[..<n], as: UTF8.self)
                    buffer.removeSubrange(...n)
                    DispatchQueue.main.async { self?.line(line, from: proc) }
                }
            }
            proc.waitUntilExit()
            DispatchQueue.main.async { self?.finished(proc) }
        }
        DispatchQueue.global(qos:.userInitiated).async {
            try? input.fileHandleForWriting.write(contentsOf: desired.data)
            try? input.fileHandleForWriting.close()
        }
    }

    private func line(_ line: String, from proc: Process) {
        guard child === proc, !stopping, !failed else { return }
        if line.hasPrefix("Extension: waiting") { update?(.approval) }
        if line.hasPrefix("Network configuration:") { update?(.applying) }
        if line.hasPrefix("Profile ") {
            guard let current, line.hasSuffix(", \(current.count) rules applied") else {
                failed = true
                update?(.error("部分规则未能加载，请重新应用。"))
                proc.terminate()
                return
            }
            update?(.ready)
        }
        if line.hasPrefix("ERROR:") {
            failed = true
            if line.contains("app is running") || line.contains("already running") {
                update?(.error("ProxyBridge 正在被占用。请先用 ⌘Q 退出它，再重试。"))
            } else if line.contains("restart") {
                update?(.error("系统正在更新网络扩展，请按 macOS 提示重启。"))
            } else {
                update?(.error("未能启用网络扩展。请在系统设置中允许 ProxyBridge 及其网络配置，再重试。"))
            }
        }
    }

    private func finished(_ proc: Process) {
        guard child === proc else { return }
        child = nil
        current = nil
        if let onExit { self.onExit = nil; onExit(); return }
        if stopping {
            stopping = false
            launch()
        } else if !failed {
            update?(.error("网络扩展连接已断开，请重试。"))
        }
    }

    func shutdown(_ completion: @escaping () -> Void) {
        guard child != nil else { completion(); return }
        onExit = completion
        apply(nil)
    }
}
