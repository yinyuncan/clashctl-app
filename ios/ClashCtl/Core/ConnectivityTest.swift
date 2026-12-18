import Foundation
import Network

/// End-to-end connectivity & proxy verification engine.
/// Uses raw NWConnection TCP sockets for proxy probes (bypassing URLSession proxy quirks)
/// plus a system URLSession check to verify whether iPad Wi-Fi PAC/Manual proxy is live.
enum ConnectivityTest {
    struct CheckItem: Identifiable {
        let id = UUID()
        let ok: Bool
        let title: String
        let detail: String
        let ms: Int?
    }

    struct Report {
        let items: [CheckItem]
        let logLines: [String]
        let systemProxyActive: Bool
        let proxyIP: String?
        let systemIP: String?
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var taken = false
        func take() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if taken { return false }
            taken = true
            return true
        }
    }

    static func runAll(pacHost: String, pacPort: Int, proxyHost: String, proxyPort: Int) async -> Report {
        var items: [CheckItem] = []
        var logs: [String] = []

        let ts = ISO8601DateFormatter().string(from: Date())
        logs.append("══ 开始验证 \(ts) ══")
        logs.append("Mac PAC: \(pacHost):\(pacPort) | Mac Clash: \(proxyHost):\(proxyPort)")

        // 1. TCP probes in parallel
        async let pacTCP = tcpProbe(host: pacHost, port: pacPort, timeout: 3)
        async let proxyTCP = tcpProbe(host: proxyHost, port: proxyPort, timeout: 3)
        let (rPacTCP, rProxyTCP) = await (pacTCP, proxyTCP)

        items.append(CheckItem(
            ok: rPacTCP.ok,
            title: "Mac PAC 端口 (\(pacHost):\(pacPort))",
            detail: rPacTCP.detail,
            ms: rPacTCP.ms
        ))
        items.append(CheckItem(
            ok: rProxyTCP.ok,
            title: "Mac Clash 端口 (\(proxyHost):\(proxyPort))",
            detail: rProxyTCP.detail,
            ms: rProxyTCP.ms
        ))
        logs.append("[TCP] PAC \(pacHost):\(pacPort) → \(rPacTCP.detail)")
        logs.append("[TCP] Clash \(proxyHost):\(proxyPort) → \(rProxyTCP.detail)")

        // 2. Proxy end-to-end via raw TCP (immune to ATS & URLSession proxy bugs)
        //    plus system Wi-Fi URLSession check in parallel
        async let proxy204 = rawHTTPViaProxy(
            proxyHost: proxyHost,
            proxyPort: proxyPort,
            targetURL: "http://connectivitycheck.gstatic.com/generate_204",
            hostHeader: "connectivitycheck.gstatic.com",
            timeout: 6
        )
        async let proxyIP = rawHTTPViaProxy(
            proxyHost: proxyHost,
            proxyPort: proxyPort,
            targetURL: "http://checkip.amazonaws.com/?t=\(Int(Date().timeIntervalSince1970))",
            hostHeader: "checkip.amazonaws.com",
            timeout: 8
        )
        async let sys204 = systemURLSession204()
        async let sysIP = systemURLSessionIP()
        let pacPreview = await PacClient.fetchPacScript(pacHost: pacHost, pacPort: pacPort)

        let (rProxy204, rProxyIP, rSys204, rSysIP) = await (proxy204, proxyIP, sys204, sysIP)

        items.append(CheckItem(
            ok: rProxy204.ok && (rProxy204.statusCode == 204 || rProxy204.statusCode == 200),
            title: "经代理 204（Mac Clash 出网）",
            detail: rProxy204.detail,
            ms: rProxy204.ms
        ))

        let sys204OK = rSys204.ok && (rSys204.statusCode == 204 || rSys204.statusCode == 200)
        items.append(CheckItem(
            ok: sys204OK,
            title: "iPad 系统当前 204（Wi-Fi 代理生效）",
            detail: rSys204.detail,
            ms: rSys204.ms
        ))

        let cleanProxyIP = extractIP(rProxyIP.body)
        let cleanSysIP = extractIP(rSysIP.body)

        items.append(CheckItem(
            ok: cleanProxyIP != nil,
            title: "经代理出口 IP（Mac Clash）",
            detail: cleanProxyIP ?? rProxyIP.detail,
            ms: rProxyIP.ms
        ))

        items.append(CheckItem(
            ok: cleanSysIP != nil,
            title: "iPad 系统出口 IP（当前 Wi-Fi）",
            detail: cleanSysIP ?? rSysIP.detail,
            ms: rSysIP.ms
        ))

        switch pacPreview {
        case .success(let script):
            let lines = script.components(separatedBy: .newlines)
            let firstRule = lines.first(where: { $0.contains("return \"PROXY ") })?
                .trimmingCharacters(in: .whitespaces)
                ?? lines.last(where: { $0.contains("return \"DIRECT\"") })?.trimmingCharacters(in: .whitespaces)
                ?? "已获取"
            items.append(CheckItem(
                ok: true,
                title: "Mac 动态 PAC 脚本",
                detail: firstRule,
                ms: nil
            ))
            logs.append("── /proxy.pac ──\n\(script)")
        case .failure(let err):
            items.append(CheckItem(
                ok: false,
                title: "Mac 动态 PAC 脚本",
                detail: err.localizedDescription,
                ms: nil
            ))
            logs.append("[PAC] 获取失败: \(err.localizedDescription)")
        }

        logs.append("[204 via Clash] \(rProxy204.detail)")
        logs.append("[204 via System] \(rSys204.detail)")
        logs.append("[IP via Clash] \(cleanProxyIP ?? rProxyIP.detail)")
        logs.append("[IP via System] \(cleanSysIP ?? rSysIP.detail)")

        let sysProxyMatch = (cleanProxyIP != nil && cleanSysIP != nil && cleanSysIP == cleanProxyIP)

        let verdict: String
        if !rProxyTCP.ok || !rProxy204.ok {
            verdict = "Mac Clash 代理不可达（请检查 Tailscale 与 Mac Clash Party）"
        } else if sysProxyMatch {
            verdict = "全链路正常：iPad Wi-Fi 代理已生效，出口与 Mac Clash 一致 (\(cleanSysIP!))"
        } else {
            verdict = "Mac Clash 正常 (出口 \(cleanProxyIP ?? "?"))，iPad 当前仍为直连 (出口 \(cleanSysIP ?? "?"))，请在 Wi-Fi 设置中填入自动代理 URL"
        }
        logs.append("结论: \(verdict)")

        return Report(
            items: items,
            logLines: logs,
            systemProxyActive: sysProxyMatch,
            proxyIP: cleanProxyIP,
            systemIP: cleanSysIP
        )
    }

    // MARK: - Raw TCP Probe

    private struct RawResult {
        let ok: Bool
        let statusCode: Int?
        let body: String
        let detail: String
        let ms: Int?
    }

    private static func tcpProbe(host: String, port: Int, timeout: TimeInterval) async -> (ok: Bool, detail: String, ms: Int?) {
        guard (1...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            return (false, "端口无效 (\(port))", nil)
        }
        let start = Date()
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let once = Once()
        return await withCheckedContinuation { cont in
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.take() {
                        let ms = Int(Date().timeIntervalSince(start) * 1000)
                        conn.cancel()
                        cont.resume(returning: (true, "CONNECT OK (\(ms) ms)", ms))
                    }
                case .failed(let err):
                    if once.take() {
                        conn.cancel()
                        cont.resume(returning: (false, "失败: \(err.localizedDescription)", nil))
                    }
                case .waiting(let err):
                    if once.take() {
                        conn.cancel()
                        cont.resume(returning: (false, "等待失败: \(err.localizedDescription)", nil))
                    }
                case .cancelled:
                    if once.take() {
                        cont.resume(returning: (false, "已取消", nil))
                    }
                default:
                    break
                }
            }
            conn.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if once.take() {
                    conn.cancel()
                    cont.resume(returning: (false, "超时 (\(Int(timeout))s)", nil))
                }
            }
        }
    }

    /// Sends an absolute-URI HTTP/1.1 GET request over a raw TCP connection to the HTTP proxy.
    private static func rawHTTPViaProxy(
        proxyHost: String,
        proxyPort: Int,
        targetURL: String,
        hostHeader: String,
        timeout: TimeInterval
    ) async -> RawResult {
        guard (1...65535).contains(proxyPort), let nwPort = NWEndpoint.Port(rawValue: UInt16(proxyPort)) else {
            return RawResult(ok: false, statusCode: nil, body: "", detail: "无效端口", ms: nil)
        }
        let start = Date()
        let conn = NWConnection(host: NWEndpoint.Host(proxyHost), port: nwPort, using: .tcp)
        let once = Once()

        return await withCheckedContinuation { cont in
            let finish: (RawResult) -> Void = { res in
                if once.take() {
                    conn.cancel()
                    cont.resume(returning: res)
                }
            }

            func receiveLoop(_ acc: Data) {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, isComplete, error in
                    var buf = acc
                    if let data { buf.append(data) }
                    if let error {
                        let ms = Int(Date().timeIntervalSince(start) * 1000)
                        if buf.isEmpty {
                            finish(RawResult(ok: false, statusCode: nil, body: "", detail: "读取失败: \(error.localizedDescription)", ms: ms))
                        } else {
                            finish(parseHTTP(buf, ms: ms))
                        }
                        return
                    }
                    if isComplete {
                        let ms = Int(Date().timeIntervalSince(start) * 1000)
                        finish(parseHTTP(buf, ms: ms))
                        return
                    }
                    if buf.count > 65536 {
                        let ms = Int(Date().timeIntervalSince(start) * 1000)
                        finish(parseHTTP(buf, ms: ms))
                        return
                    }
                    receiveLoop(buf)
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let req = "GET \(targetURL) HTTP/1.1\r\nHost: \(hostHeader)\r\nUser-Agent: ClashCtl/2.0\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n"
                    conn.send(content: Data(req.utf8), completion: .contentProcessed { err in
                        if let err {
                            finish(RawResult(ok: false, statusCode: nil, body: "", detail: "发送失败: \(err.localizedDescription)", ms: nil))
                            return
                        }
                        receiveLoop(Data())
                    })
                case .failed(let err):
                    finish(RawResult(ok: false, statusCode: nil, body: "", detail: "连接失败: \(err.localizedDescription)", ms: nil))
                case .waiting(let err):
                    finish(RawResult(ok: false, statusCode: nil, body: "", detail: "等待失败: \(err.localizedDescription)", ms: nil))
                default:
                    break
                }
            }
            conn.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                finish(RawResult(ok: false, statusCode: nil, body: "", detail: "超时 (\(Int(timeout))s)", ms: ms))
            }
        }
    }

    private static func parseHTTP(_ data: Data, ms: Int) -> RawResult {
        guard let raw = String(data: data, encoding: .utf8) else {
            return RawResult(ok: false, statusCode: nil, body: "", detail: "非 UTF-8 响应 (\(data.count)B)", ms: ms)
        }
        let parts = raw.components(separatedBy: "\r\n\r\n")
        let headerLines = (parts.first ?? "").components(separatedBy: "\r\n")
        let statusLine = headerLines.first ?? "(空响应)"
        let tokens = statusLine.split(separator: " ")
        let code = tokens.count >= 2 ? Int(tokens[1]) : nil
        let body = parts.count > 1 ? parts.dropFirst().joined(separator: "\r\n\r\n").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let ok = code.map { (200...399).contains($0) } ?? false
        return RawResult(
            ok: ok,
            statusCode: code,
            body: body,
            detail: "\(statusLine) (\(ms) ms)",
            ms: ms
        )
    }

    // MARK: - System URLSession Checks (follows iPad Wi-Fi PAC / Manual proxy)

    private static func systemURLSession204() async -> RawResult {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let s = URLSession(configuration: cfg)
        defer { s.invalidateAndCancel() }
        let start = Date()
        let url = URL(string: "http://connectivitycheck.gstatic.com/generate_204?t=\(Int(Date().timeIntervalSince1970))")!
        do {
            let (_, resp) = try await s.data(from: url)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let ok = code == 204 || code == 200
            return RawResult(ok: ok, statusCode: code, body: "", detail: "HTTP \(code) (\(ms) ms)", ms: ms)
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return RawResult(ok: false, statusCode: nil, body: "", detail: "失败: \(error.localizedDescription) (\(ms) ms)", ms: ms)
        }
    }

    private static func systemURLSessionIP() async -> RawResult {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let s = URLSession(configuration: cfg)
        defer { s.invalidateAndCancel() }
        let start = Date()
        let url = URL(string: "https://checkip.amazonaws.com/?t=\(Int(Date().timeIntervalSince1970))")!
        do {
            let (data, resp) = try await s.data(from: url)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let body = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let ok = code == 200 && !body.isEmpty
            return RawResult(ok: ok, statusCode: code, body: body, detail: ok ? "\(body) (\(ms) ms)" : "HTTP \(code)", ms: ms)
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return RawResult(ok: false, statusCode: nil, body: "", detail: "失败: \(error.localizedDescription) (\(ms) ms)", ms: ms)
        }
    }

    private static func extractIP(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 64 else { return nil }
        let v4 = trimmed.split(separator: ".")
        if v4.count == 4, v4.allSatisfy({ Int($0).map { (0...255).contains($0) } ?? false }) {
            return trimmed
        }
        if trimmed.contains(":"), trimmed.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) {
            return trimmed
        }
        return nil
    }
}
