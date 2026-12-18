import Foundation

/// HTTP control client talking directly to Mac's `clashctl-pacd` service over Tailscale.
/// Uses a proxy-bypassed ephemeral URLSession so control requests never loop through Wi-Fi proxies.
enum PacClient {
    struct PacStatus: Decodable, Equatable {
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

    enum ClientError: LocalizedError {
        case badURL
        case httpStatus(Int, String)
        case decodeFailed(String)

        var errorDescription: String? {
            switch self {
            case .badURL: return "无效的 Mac 服务地址"
            case .httpStatus(let code, let body):
                return "HTTP \(code): \(body.prefix(120))"
            case .decodeFailed(let msg):
                return "响应解析失败: \(msg)"
            }
        }
    }

    private static func makeSession(timeout: TimeInterval = 5) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 2
        cfg.connectionProxyDictionary = [:]
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: cfg)
    }

    static func fetchStatus(pacHost: String, pacPort: Int) async -> Result<PacStatus, Error> {
        await requestJSON(path: "/status", method: "GET", pacHost: pacHost, pacPort: pacPort)
    }

    static func setEnabled(_ enabled: Bool, pacHost: String, pacPort: Int) async -> Result<PacStatus, Error> {
        await requestJSON(path: enabled ? "/on" : "/off", method: "POST", pacHost: pacHost, pacPort: pacPort)
    }

    static func toggle(pacHost: String, pacPort: Int) async -> Result<PacStatus, Error> {
        await requestJSON(path: "/toggle", method: "POST", pacHost: pacHost, pacPort: pacPort)
    }

    static func fetchPacScript(pacHost: String, pacPort: Int) async -> Result<String, Error> {
        guard let url = URL(string: "http://\(pacHost):\(pacPort)/proxy.pac") else {
            return .failure(ClientError.badURL)
        }
        let s = makeSession(timeout: 5)
        defer { s.invalidateAndCancel() }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        do {
            let (data, resp) = try await s.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data, encoding: .utf8) ?? ""
            guard (200...299).contains(code) else {
                return .failure(ClientError.httpStatus(code, text))
            }
            return .success(text)
        } catch {
            return .failure(error)
        }
    }

    private static func requestJSON(path: String, method: String, pacHost: String, pacPort: Int) async -> Result<PacStatus, Error> {
        guard let url = URL(string: "http://\(pacHost):\(pacPort)\(path)") else {
            return .failure(ClientError.badURL)
        }
        let s = makeSession(timeout: 5)
        defer { s.invalidateAndCancel() }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        do {
            let (data, resp) = try await s.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                let body = String(data: data, encoding: .utf8) ?? ""
                return .failure(ClientError.httpStatus(code, body))
            }
            do {
                let status = try JSONDecoder().decode(PacStatus.self, from: data)
                return .success(status)
            } catch {
                return .failure(ClientError.decodeFailed(error.localizedDescription))
            }
        } catch {
            return .failure(error)
        }
    }
}
