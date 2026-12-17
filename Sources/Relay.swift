import Foundation
import Network

struct Destination: Identifiable {
    let host: String
    let port: UInt16
    var id: String { "\(host):\(port)" }
    var attempts = 0
    var active = 0
    var failures = 0
    var sent: Int64 = 0
    var received: Int64 = 0
    var last = Date()
    var outcome = "建立中"
}

struct Meter {
    var destinations: [String: Destination] = [:]
    var sent: Int64 = 0
    var received: Int64 = 0
    var connected = 0
    var failed = 0
    var active = 0
    var samples = Array(repeating: 0.0, count: 60)
    var total: Int64 { sent + received }
}

// One authenticated loopback listener per app. The extension attaches the app's
// credentials to CONNECT, so each flow is attributed without examining HTTPS.
final class Relay {
    static let queue = DispatchQueue(label: "Flow.Tunnels", qos: .userInitiated)
    let password = UUID().uuidString
    let listener: NWListener
    private var sessions: [UUID: Tunnel] = [:]
    private var upstream: UInt16
    fileprivate var meter = Meter()
    private var previous: Int64 = 0
    private var sampledAt = ProcessInfo.processInfo.systemUptime
    private var stopped = false

    init(upstream: UInt16) throws {
        self.upstream = upstream
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start(_ change: @escaping (UInt16?) -> Void) {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, !self.stopped else { return }
            switch state {
            case .ready: change(self.listener.port?.rawValue)
            case .failed: change(nil)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, !self.stopped, self.sessions.count < 512 else {
                connection.cancel()
                return
            }
            let tunnel = Tunnel(relay: self, client: connection, upstream: self.upstream)
            self.sessions[tunnel.id] = tunnel
            tunnel.start()
        }
        listener.start(queue: Self.queue)
    }

    func update(upstream: UInt16) {
        Self.queue.async {
            guard self.upstream != upstream else { return }
            self.upstream = upstream
            for tunnel in Array(self.sessions.values) { tunnel.finish() }
        }
    }

    func stop() {
        Self.queue.async {
            self.stopped = true
            self.listener.cancel()
            for tunnel in Array(self.sessions.values) { tunnel.finish() }
        }
    }

    func read(_ completion: @escaping (Meter) -> Void) {
        Self.queue.async {
            let now = ProcessInfo.processInfo.systemUptime
            let rate = Double(self.meter.total - self.previous) / max(now-self.sampledAt, 0.05)
            self.previous = self.meter.total
            self.sampledAt = now
            self.meter.samples.removeFirst()
            self.meter.samples.append(rate)
            if self.meter.destinations.count > 240 {
                let idle = self.meter.destinations.values.filter { $0.active == 0 }
                let expired = idle.sorted { $0.last < $1.last }.prefix(self.meter.destinations.count - 200)
                for item in expired { self.meter.destinations.removeValue(forKey: item.id) }
            }
            completion(self.meter)
        }
    }

    fileprivate func release(_ id: UUID) { sessions.removeValue(forKey: id) }
}

private final class Tunnel {
    let id = UUID()
    let client: NWConnection
    private weak var relay: Relay?
    private var server: NWConnection?
    private let upstream: UInt16
    private(set) var host = ""
    private var key = ""
    private var open = false
    private var done = false
    private var timeout: DispatchWorkItem?
    private var finishedHalves = 0
    private var firstBlock = Data()
    private var readingHello = false
    private var dialing = false
    private var upstreamReady = false

    init(relay: Relay, client: NWConnection, upstream: UInt16) {
        self.relay = relay
        self.client = client
        self.upstream = upstream
    }

    func start() {
        let expiry = DispatchWorkItem { [weak self] in self?.fail("连接超时") }
        timeout = expiry
        Relay.queue.asyncAfter(deadline: .now() + 15, execute: expiry)
        client.start(queue: Relay.queue)
        readHeader(client) { [weak self] request, rest in
            self?.accept(request, rest: rest)
        }
    }

    private func readHeader(_ peer: NWConnection, accumulated: Data = Data(),
                            then: @escaping (String, Data) -> Void) {
        peer.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk,_,eof,error in
            guard let self, !self.done else { return }
            guard let chunk, error == nil else { self.fail("握手中断"); return }
            let all = accumulated + chunk
            if let marker = all.range(of: Data("\r\n\r\n".utf8)) {
                guard marker.lowerBound <= 16384,
                      let text = String(data: all[..<marker.lowerBound], encoding: .utf8) else {
                    self.fail("握手异常"); return
                }
                then(text, Data(all[marker.upperBound...]))
            } else if !eof && all.count < 16384 {
                self.readHeader(peer, accumulated: all, then: then)
            } else {
                self.fail("握手异常")
            }
        }
    }

    private func accept(_ header: String, rest: Data) {
        guard let relay else { finish(); return }
        let lines = header.components(separatedBy: "\r\n")
        let pieces = lines[0].split(separator: " ")
        let auth = Data("flow:\(relay.password)".utf8).base64EncodedString()
        guard lines.contains("Proxy-Authorization: Basic " + auth),
              pieces.count == 3, pieces[0] == "CONNECT", pieces[2] == "HTTP/1.1",
              let separator = pieces[1].lastIndex(of: ":"),
              let port = UInt16(pieces[1][pieces[1].index(after: separator)...]), port > 0
        else { finish(); return }
        let remote = String(pieces[1][..<separator]).lowercased()
        guard !remote.isEmpty, remote.count <= 255,
              remote.range(of: #"^[a-z0-9._:\[\]-]+$"#,options: .regularExpression) != nil,
              !remote.hasPrefix("127."), remote != "[::1]", remote != "localhost"
        else { finish(); return }
        host = remote
        guard port == 443 else {
            firstBlock = rest
            connect(port)
            return
        }
        // Only the selected app's web traffic needs name recovery. A server-first
        // protocol on 443 is allowed to proceed by IP after a short grace period.
        let ready = Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8)
        client.send(content: ready, completion: .contentProcessed { [weak self] error in
            guard let self, !self.done else { return }
            guard error == nil else { self.finish(); return }
            self.firstBlock = rest
            self.readHello()
            Relay.queue.asyncAfter(deadline:.now()+0.7) { [weak self] in self?.connect(443) }
        })
    }

    private func readHello() {
        if dialing {
            if upstreamReady, let server { forward(client, to:server, initial:firstBlock); firstBlock = Data() }
            return
        }
        if let byte = firstBlock.first, byte != 22 { connect(443); return }
        if firstBlock.count >= 5 {
            let length = Int(firstBlock[3])*256 + Int(firstBlock[4])
            if length > 16384 || firstBlock.count >= length+5 {
                host = ServerName.read(firstBlock) ?? host
                connect(443)
                return
            }
        }
        readingHello = true
        client.receive(minimumIncompleteLength:1, maximumLength:16389-firstBlock.count) { [weak self] data,_,_,error in
            guard let self, !self.done else { return }
            self.readingHello = false
            guard let data, !data.isEmpty, error == nil else { self.finish(); return }
            self.firstBlock.append(data)
            self.readHello()
        }
    }

    private func connect(_ port:UInt16) {
        guard !done, !dialing, let relay else { return }
        dialing = true
        let endpoint = Destination(host: host, port: port)
        key = endpoint.id
        relay.meter.destinations[key, default: endpoint].attempts += 1
        relay.meter.destinations[key]?.last = Date()

        guard let proxyPort = NWEndpoint.Port(rawValue: upstream), upstream != relay.listener.port?.rawValue else {
            fail("端口冲突"); return
        }
        let target = NWConnection(host: .ipv4(.loopback), port: proxyPort, using: .tcp)
        server = target
        target.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .waiting: self?.fail("代理不可用")
            default: break
            }
        }
        target.start(queue: Relay.queue)
        // Recreate the CONNECT envelope so local credentials never reach the upstream.
        let envelope = "CONNECT \(key) HTTP/1.1\r\nHost: \(key)\r\n\r\n"
        target.send(content: Data(envelope.utf8), completion: .contentProcessed { [weak self] error in
            guard let self, !self.done else { return }
            guard error == nil else { self.fail("代理不可用"); return }
            self.readHeader(target) { [weak self] response, incoming in
                guard let self, !self.done, let relay = self.relay else { return }
                let status = response.components(separatedBy: "\r\n")[0].split(separator: " ")
                guard status.count >= 2, status[0].hasPrefix("HTTP/"), let code = Int(status[1]) else {
                    self.fail("响应无效"); return
                }
                guard (200...299).contains(code) else { self.fail("HTTP \(code)"); return }
                self.timeout?.cancel()
                self.open = true
                relay.meter.active += 1
                relay.meter.connected += 1
                relay.meter.destinations[self.key]?.active += 1
                relay.meter.destinations[self.key]?.outcome = "已转发"
                let start = { [weak self] in
                    guard let self, !self.done else { return }
                    self.upstreamReady = true
                    if !self.readingHello {
                        self.forward(self.client, to:target, initial:self.firstBlock)
                        self.firstBlock = Data()
                    }
                    self.forward(target, to: self.client, initial: incoming)
                }
                if port == 443 { start() }
                else {
                    let ready = Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8)
                    self.client.send(content: ready, completion: .contentProcessed { [weak self] error in
                        if error != nil { self?.finish() } else { start() }
                    })
                }
            }
        })
    }

    private func forward(_ source: NWConnection, to sink: NWConnection, initial: Data? = nil) {
        if let initial, !initial.isEmpty {
            push(initial, from: source, to: sink, last: false)
            return
        }
        source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data,_,eof,error in
            guard let self, !self.done else { return }
            guard error == nil else { self.finish(); return }
            self.push(data, from: source, to: sink, last: eof)
        }
    }

    private func push(_ data: Data?, from source: NWConnection, to sink: NWConnection, last: Bool) {
        let size = Int64(data?.count ?? 0)
        sink.send(content: data, contentContext: last ? .finalMessage : .defaultMessage,
                  isComplete: true, completion: .contentProcessed { [weak self] error in
            guard let self, !self.done, let relay = self.relay else { return }
            guard error == nil else { self.finish(); return }
            if source === self.client {
                relay.meter.sent += size
                relay.meter.destinations[self.key]?.sent += size
            } else {
                relay.meter.received += size
                relay.meter.destinations[self.key]?.received += size
            }
            if last {
                self.finishedHalves += 1
                if self.finishedHalves == 2 { self.finish() }
                else { Relay.queue.asyncAfter(deadline: .now()+30) { [weak self] in self?.finish() } }
            } else {
                self.forward(source, to: sink)
            }
        })
    }

    private func fail(_ reason: String) {
        guard !done else { return }
        if !open && !key.isEmpty {
            relay?.meter.failed += 1
            relay?.meter.destinations[key]?.failures += 1
            relay?.meter.destinations[key]?.outcome = reason
        }
        finish()
    }

    func finish() {
        guard !done else { return }
        done = true
        timeout?.cancel()
        if open {
            relay?.meter.active -= 1
            relay?.meter.destinations[key]?.active -= 1
        }
        server?.cancel()
        client.cancel()
        relay?.release(id)
    }
}
