import Darwin
import Foundation
import Network

/// Lightweight dynamic PAC & control server for ClashCtl iOS clients.
///
/// Listens on TCP port 7895 by default (reachable over Tailscale at <your-mac-tailscale-ip>:7895).
/// Serves a dynamically toggled PAC file at `/proxy.pac` and JSON control API at
/// `/status`, `/on`, `/off`, `/toggle`, plus a tiny HTML UI at `/`.
///
/// Configuration (highest priority first):
///   1. CLI flags:   --port / --proxy-host / --proxy-port
///   2. Environment: CLASHCTL_PAC_PORT / CLASHCTL_PROXY_HOST / CLASHCTL_PROXY_PORT
///      (loaded by install-pacd.sh from the repo-root .env)
///   3. Auto-detect: proxyHost falls back to this machine's Tailscale IPv4 (100.64.0.0/10).
///
/// Security: only accepts requests from loopback, Tailscale (100.64.0.0/10,
/// fd7a:115c:a1e0::/48), and RFC1918 private LANs.

struct Config {
    var listenPort: UInt16 = 7895
    var proxyHost: String = ""
    var proxyPort: Int = 7890
    var statePath: String

    static func loadDefault() -> Config {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dir = "\(home)/.config/clashctl-pacd"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var cfg = Config(statePath: "\(dir)/state.json")
        if let p = env["CLASHCTL_PAC_PORT"].flatMap(UInt16.init), p > 0 { cfg.listenPort = p }
        if let p = env["CLASHCTL_PROXY_PORT"].flatMap(Int.init), (1...65535).contains(p) { cfg.proxyPort = p }
        let h = (env["CLASHCTL_PROXY_HOST"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !h.isEmpty { cfg.proxyHost = h }
        if cfg.proxyHost.isEmpty {
            cfg.proxyHost = detectTailscaleIP() ?? "127.0.0.1"
        }
        return cfg
    }

    /// First 100.64.0.0/10 IPv4 address on any interface (utun*, typically Tailscale).
    static func detectTailscaleIP() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        defer { freeifaddrs(ifaddr) }
        var cur = ifaddr
        while let p = cur {
            let ifa = p.pointee
            if let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(buf.count)) != nil {
                    let ip = String(cString: buf)
                    let o = ip.split(separator: ".").compactMap { Int($0) }
                    if o.count == 4, o[0] == 100, (64...127).contains(o[1]) {
                        return ip
                    }
                }
            }
            cur = ifa.ifa_next
        }
        return nil
    }
}

struct PersistedState: Codable {
    var enabled: Bool
}

struct StatusPayload: Codable {
    let ok: Bool
    let enabled: Bool
    let mode: String
    let pacUrl: String
    let proxyHost: String
    let proxyPort: Int
    let listenPort: Int
    let mihomoReachable: Bool
    let pacHits: Int
    let lastPacFetchAt: String?
    let lastPacClientIP: String?
    let updatedAt: String
}

final class PacServer {
    private let config: Config
    private let queue = DispatchQueue(label: "com.yuncan.clashctl.pacd", qos: .userInitiated)
    private var enabled: Bool
    private var pacHits: Int = 0
    private var lastPacFetchAt: String?
    private var lastPacClientIP: String?
    private var cachedMihomoUp: Bool = false
    private var lastMihomoCheck: Date = .distantPast
    private var listener: NWListener?

    private let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    init(config: Config) {
        self.config = config
        if let data = try? Data(contentsOf: URL(fileURLWithPath: config.statePath)),
           let st = try? JSONDecoder().decode(PersistedState.self, from: data) {
            self.enabled = st.enabled
        } else {
            self.enabled = true
        }
    }

    func start() {
        // Bind to all interfaces so the server starts cleanly at login even before
        // Tailscale's utun interface comes up; access is restricted by isAllowedClient().
        guard let port = NWEndpoint.Port(rawValue: config.listenPort) else {
            fputs("Invalid listen port: \(config.listenPort)\n", stderr)
            exit(1)
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.includePeerToPeer = true
        do {
            let l = try NWListener(using: params, on: port)
            self.listener = l
            l.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    print("[clashctl-pacd] listening on 0.0.0.0:\(self.config.listenPort) -> proxy \(self.config.proxyHost):\(self.config.proxyPort) (enabled=\(self.enabled))")
                    fflush(stdout)
                case .failed(let err):
                    fputs("[clashctl-pacd] listener failed: \(err)\n", stderr)
                    fflush(stderr)
                    exit(1)
                default:
                    break
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            l.start(queue: queue)
        } catch {
            fputs("[clashctl-pacd] failed to create listener: \(error)\n", stderr)
            exit(1)
        }
    }

    private func saveState() {
        let st = PersistedState(enabled: enabled)
        if let data = try? JSONEncoder().encode(st) {
            try? data.write(to: URL(fileURLWithPath: config.statePath), options: .atomic)
        }
    }

    private func isAllowedClient(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        let raw: String
        switch host {
        case .ipv4(let v4):
            raw = "\(v4)"
        case .ipv6(let v6):
            raw = "\(v6)"
        case .name(let n, _):
            raw = n
        @unknown default:
            return false
        }
        // Strip IPv6 scope / IPv4-mapped prefix
        let clean = raw.components(separatedBy: "%").first ?? raw
        if clean == "127.0.0.1" || clean == "::1" || clean == "localhost" { return true }
        if clean.hasPrefix("::ffff:") {
            return isAllowedIPv4(String(clean.dropFirst(7)))
        }
        if clean.contains(":") {
            let lower = clean.lowercased()
            return lower.hasPrefix("fd7a:115c:a1e0:") || lower.hasPrefix("fe80:")
        }
        return isAllowedIPv4(clean)
    }

    private func isAllowedIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        let (a, b) = (parts[0], parts[1])
        if a == 127 { return true }
        if a == 10 { return true }
        if a == 192 && b == 168 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 100 && (64...127).contains(b) { return true } // Tailscale CGNAT
        if a == 169 && b == 254 { return true } // Link-local
        return false
    }

    private func clientIP(_ endpoint: NWEndpoint) -> String {
        guard case .hostPort(let host, _) = endpoint else { return "unknown" }
        switch host {
        case .ipv4(let v4): return "\(v4)".components(separatedBy: "%").first ?? "\(v4)"
        case .ipv6(let v6): return "\(v6)".components(separatedBy: "%").first ?? "\(v6)"
        case .name(let n, _): return n
        @unknown default: return "unknown"
        }
    }

    private func checkMihomoReachable() -> Bool {
        let now = Date()
        if now.timeIntervalSince(lastMihomoCheck) < 3.0 {
            return cachedMihomoUp
        }
        lastMihomoCheck = now
        // Check mihomo control unix socket first (Clash Party), fallback to TCP probe on proxyPort.
        if checkMihomoUnixSocket() {
            cachedMihomoUp = true
            return true
        }
        cachedMihomoUp = checkTCP(host: "127.0.0.1", port: config.proxyPort)
        return cachedMihomoUp
    }

    private func checkMihomoUnixSocket() -> Bool {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: "/tmp") else { return false }
        for name in entries where name.hasPrefix("mihomo-party-") && name.hasSuffix(".sock") && !name.contains("helper") {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let path = "/tmp/\(name)"
            let pathBytes = path.utf8CString
            let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
            guard pathBytes.count <= maxLen else { continue }
            withUnsafeMutableBytes(of: &addr.sun_path) { dst in
                for i in 0..<pathBytes.count {
                    dst[i] = UInt8(bitPattern: pathBytes[i])
                }
            }
            var tv = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            let res = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if res == 0 {
                let req = "GET /version HTTP/1.0\r\nHost: localhost\r\n\r\n"
                _ = req.withCString { send(fd, $0, strlen($0), 0) }
                var buf = [UInt8](repeating: 0, count: 256)
                let n = recv(fd, &buf, buf.count, 0)
                if n > 0, let s = String(bytes: buf[0..<n], encoding: .utf8), s.contains("200 OK") {
                    return true
                }
            }
        }
        return false
    }

    private func checkTCP(host: String, port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        addr.sin_addr.s_addr = inet_addr(host)
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    private func pacScript() -> String {
        if enabled {
            return """
            // clashctl dynamic PAC (mode: proxy -> \(config.proxyHost):\(config.proxyPort))
            function isPrivateHost(h) {
              if (isPlainHostName(h)) return true;
              var host = h.toLowerCase();
              if (host === "localhost" ||
                  dnsDomainIs(host, ".local") ||
                  dnsDomainIs(host, ".ts.net") ||
                  host.indexOf("fdaa:") === 0 ||
                  host.indexOf("fd7a:115c:a1e0:") === 0 ||
                  host.indexOf("fe80:") === 0 ||
                  host === "::1") {
                return true;
              }
              return /^(127\\.|10\\.|192\\.168\\.|169\\.254\\.|0\\.|100\\.(6[4-9]|[7-9]\\d|1[01]\\d|12[0-7])\\.|172\\.(1[6-9]|2\\d|3[01])\\.)/.test(host);
            }

            function FindProxyForURL(url, host) {
              if (isPrivateHost(host)) {
                return "DIRECT";
              }
              return "PROXY \(config.proxyHost):\(config.proxyPort); SOCKS \(config.proxyHost):\(config.proxyPort); DIRECT";
            }
            """
        } else {
            return """
            // clashctl dynamic PAC (mode: direct)
            function FindProxyForURL(url, host) {
              return "DIRECT";
            }
            """
        }
    }

    private func statusJSON() -> Data {
        let payload = StatusPayload(
            ok: true,
            enabled: enabled,
            mode: enabled ? "proxy" : "direct",
            pacUrl: "http://\(config.proxyHost):\(config.listenPort)/proxy.pac",
            proxyHost: config.proxyHost,
            proxyPort: config.proxyPort,
            listenPort: Int(config.listenPort),
            mihomoReachable: checkMihomoReachable(),
            pacHits: pacHits,
            lastPacFetchAt: lastPacFetchAt,
            lastPacClientIP: lastPacClientIP,
            updatedAt: isoFormatter.string(from: Date())
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? enc.encode(payload)) ?? Data("{\"ok\":false}".utf8)
    }

    private func htmlPage() -> String {
        let stateText = enabled ? "代理已开启 (\(config.proxyHost):\(config.proxyPort))" : "直连 (DIRECT)"
        let btnLabel = enabled ? "切换为直连" : "开启 Mac Clash 代理"
        return """
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>ClashCtl PAC</title>
        <style>body{font-family:-apple-system,sans-serif;max-width:520px;margin:40px auto;padding:0 16px}
        .card{background:#f5f5f7;border-radius:14px;padding:20px;margin-bottom:16px}
        code{background:#e5e5ea;padding:3px 6px;border-radius:6px}
        a.btn{display:inline-block;padding:10px 16px;background:#007aff;color:#fff;text-decoration:none;border-radius:10px;margin-right:8px}
        </style></head><body>
        <h2>ClashCtl Mac PAC 控制台</h2>
        <div class="card">
          <p><b>当前状态：</b>\(stateText)</p>
          <p><b>PAC URL：</b><code>http://\(config.proxyHost):\(config.listenPort)/proxy.pac</code></p>
          <p><b>Mac mihomo：</b>\(checkMihomoReachable() ? "正常" : "未检测到")</p>
          <p><b>iPad PAC 拉取次数：</b>\(pacHits)\(lastPacFetchAt.map { "（最近 \($0)，来自 \(lastPacClientIP ?? "?")）" } ?? "")</p>
        </div>
        <a class="btn" href="/toggle">\(btnLabel)</a>
        <a class="btn" href="/proxy.pac">查看 PAC 脚本</a>
        </body></html>
        """
    }

    private func sendResponse(_ conn: NWConnection, status: String, contentType: String, body: Data, extraHeaders: String = "") {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store, no-cache, must-revalidate, max-age=0\r\n"
        header += "Pragma: no-cache\r\n"
        header += "Expires: 0\r\n"
        header += extraHeaders
        header += "Connection: close\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        conn.send(content: data, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        guard isAllowedClient(conn.endpoint) else {
            sendResponse(conn, status: "403 Forbidden", contentType: "text/plain", body: Data("Forbidden\n".utf8))
            return
        }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, error in
            guard let self else { conn.cancel(); return }
            guard let data, error == nil, let req = String(data: data, encoding: .utf8),
                  let firstLine = req.components(separatedBy: "\r\n").first else {
                conn.cancel()
                return
            }
            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.sendResponse(conn, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request\n".utf8))
                return
            }
            let method = String(parts[0])
            let rawPath = String(parts[1]).components(separatedBy: "?").first ?? "/"
            let remoteIP = self.clientIP(conn.endpoint)

            switch (method, rawPath) {
            case (_, "/proxy.pac"):
                self.pacHits += 1
                let ts = self.isoFormatter.string(from: Date())
                self.lastPacFetchAt = ts
                self.lastPacClientIP = remoteIP
                print("[clashctl-pacd] \(ts) PAC hit #\(self.pacHits) from \(remoteIP) (enabled=\(self.enabled))")
                fflush(stdout)
                let body = Data(self.pacScript().utf8)
                self.sendResponse(conn, status: "200 OK", contentType: "application/x-ns-proxy-autoconfig; charset=utf-8", body: body)

            case ("GET", "/status"):
                self.sendResponse(conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: self.statusJSON())

            case (_, "/on"):
                self.enabled = true
                self.saveState()
                print("[clashctl-pacd] mode -> proxy (by \(remoteIP))")
                fflush(stdout)
                self.sendResponse(conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: self.statusJSON())

            case (_, "/off"):
                self.enabled = false
                self.saveState()
                print("[clashctl-pacd] mode -> direct (by \(remoteIP))")
                fflush(stdout)
                self.sendResponse(conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: self.statusJSON())

            case (_, "/toggle"):
                self.enabled.toggle()
                self.saveState()
                print("[clashctl-pacd] mode -> \(self.enabled ? "proxy" : "direct") (toggle by \(remoteIP))")
                fflush(stdout)
                self.sendResponse(conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: self.statusJSON())

            case ("GET", "/"):
                self.sendResponse(conn, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(self.htmlPage().utf8))

            default:
                self.sendResponse(conn, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found\n".utf8))
            }
        }
    }
}

// MARK: - CLI entry

let args = Array(CommandLine.arguments.dropFirst())
if let cmd = args.first, ["status", "on", "off", "toggle", "pac"].contains(cmd) {
    let port = ProcessInfo.processInfo.environment["CLASHCTL_PAC_PORT"].flatMap(UInt16.init) ?? 7895
    let endpoint = cmd == "status" ? "status" : (cmd == "pac" ? "proxy.pac" : cmd)
    let url = URL(string: "http://127.0.0.1:\(port)/\(endpoint)")!
    var req = URLRequest(url: url)
    req.httpMethod = (cmd == "status" || cmd == "pac") ? "GET" : "POST"
    req.timeoutInterval = 3
    let sem = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: req) { data, _, err in
        if let err {
            fputs("Error connecting to clashctl-pacd on 127.0.0.1:\(port): \(err.localizedDescription)\n", stderr)
            exit(1)
        }
        if let data, let str = String(data: data, encoding: .utf8) {
            print(str)
        }
        sem.signal()
    }.resume()
    _ = sem.wait(timeout: .now() + 4)
    exit(0)
}

var cfg = Config.loadDefault()
var i = 0
while i < args.count {
    switch args[i] {
    case "--port":
        if i + 1 < args.count, let p = UInt16(args[i + 1]) { cfg.listenPort = p; i += 1 }
    case "--proxy-host":
        if i + 1 < args.count { cfg.proxyHost = args[i + 1]; i += 1 }
    case "--proxy-port":
        if i + 1 < args.count, let p = Int(args[i + 1]) { cfg.proxyPort = p; i += 1 }
    default:
        break
    }
    i += 1
}

let server = PacServer(config: cfg)
server.start()
dispatchMain()
