import Foundation
import CFNetwork

/// Persistent configuration + read-only inspection of iOS's effective Wi-Fi proxy settings.
///
/// Build-time defaults come from `GeneratedConfig.plist` (written by ../build-install.sh from
/// the repo-root `.env`). When the plist is absent (e.g. building from Xcode directly) the
/// generic fallbacks below apply; everything remains editable in the in-app settings sheet.
enum ProxyStore {
    private static let bundled: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "GeneratedConfig", withExtension: "plist"),
              let dict = NSDictionary(contentsOf: url) as? [String: Any] else { return [:] }
        return dict
    }()

    private static func cfgString(_ key: String, fallback: String) -> String {
        let v = bundled[key] as? String ?? ""
        return v.isEmpty ? fallback : v
    }

    private static func cfgInt(_ key: String, fallback: Int) -> Int {
        if let n = bundled[key] as? Int, (1...65535).contains(n) { return n }
        if let s = bundled[key] as? String, let n = Int(s), (1...65535).contains(n) { return n }
        return fallback
    }

    static let defaultProxyHost = cfgString("proxy_host", fallback: "100.64.0.1")
    static let defaultProxyPort = cfgInt("proxy_port", fallback: 7890)
    static let defaultPacPort = cfgInt("pac_port", fallback: 7895)

    private static let d = UserDefaults.standard
    private enum K {
        static let proxyHost = "clashctl_proxy_host"
        static let proxyPort = "clashctl_proxy_port"
        static let pacHost = "clashctl_pac_host"
        static let pacPort = "clashctl_pac_port"
    }

    static var proxyHost: String {
        get {
            let v = d.string(forKey: K.proxyHost)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? defaultProxyHost : v
        }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: K.proxyHost) }
    }

    static var proxyPort: Int {
        get {
            let p = d.object(forKey: K.proxyPort) as? Int ?? defaultProxyPort
            return (1...65535).contains(p) ? p : defaultProxyPort
        }
        set { d.set((1...65535).contains(newValue) ? newValue : defaultProxyPort, forKey: K.proxyPort) }
    }

    static var pacHost: String {
        get {
            let v = d.string(forKey: K.pacHost)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? proxyHost : v
        }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: K.pacHost) }
    }

    static var pacPort: Int {
        get {
            let p = d.object(forKey: K.pacPort) as? Int ?? defaultPacPort
            return (1...65535).contains(p) ? p : defaultPacPort
        }
        set { d.set((1...65535).contains(newValue) ? newValue : defaultPacPort, forKey: K.pacPort) }
    }

    static var pacURL: String { "http://\(pacHost):\(pacPort)/proxy.pac" }
    static var proxyAddress: String { "\(proxyHost):\(proxyPort)" }

    struct SystemProxyInfo {
        enum Mode: Equatable {
            case none
            case pac(String)
            case pacInline
            case manual(host: String, port: Int)
        }

        let mode: Mode
        let raw: [String: Any]

        var summary: String {
            switch mode {
            case .none:
                return "未配置（需在 Wi-Fi 设置中填入自动代理）"
            case .pac(let url):
                return "自动 PAC → \(url)"
            case .pacInline:
                return "已启用自动 PAC"
            case .manual(let host, let port):
                return "手动 HTTP → \(host):\(port)"
            }
        }

        var isConfigured: Bool {
            if case .none = mode { return false }
            return true
        }
    }

    static func systemProxy() -> SystemProxyInfo {
        guard let unmanaged = CFNetworkCopySystemProxySettings() else {
            return SystemProxyInfo(mode: .none, raw: [:])
        }
        let dict = (unmanaged.takeRetainedValue() as? [String: Any]) ?? [:]
        if (dict["ProxyAutoConfigEnable"] as? Int) == 1 {
            if let url = dict["ProxyAutoConfigURLString"] as? String, !url.isEmpty {
                return SystemProxyInfo(mode: .pac(url), raw: dict)
            }
            return SystemProxyInfo(mode: .pacInline, raw: dict)
        }
        if (dict["HTTPEnable"] as? Int) == 1,
           let host = dict["HTTPProxy"] as? String, !host.isEmpty {
            let port = dict["HTTPPort"] as? Int ?? 0
            return SystemProxyInfo(mode: .manual(host: host, port: port), raw: dict)
        }
        return SystemProxyInfo(mode: .none, raw: dict)
    }
}
