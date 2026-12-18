import Foundation
import Darwin

/// Tailscale interface detection via getifaddrs (100.64.0.0/10 CGNAT address on utun*).
enum Tailscale {
    struct Status: Equatable {
        let connected: Bool
        let ip: String?
        let interfaces: [String]
    }

    static func check() -> Status {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else {
            return Status(connected: false, ip: nil, interfaces: [])
        }
        defer { freeifaddrs(ifaddr) }

        var cgnatIP: String?
        var utunNames: Set<String> = []
        var cur = ifaddr
        while let p = cur {
            let ifa = p.pointee
            let name = ifa.ifa_name.map { String(cString: $0) } ?? ""
            if name.hasPrefix("utun") {
                utunNames.insert(name)
            }
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
               let ip = ipv4String(addr) {
                let o = ip.split(separator: ".").compactMap { Int($0) }
                if o.count == 4, o[0] == 100, (64...127).contains(o[1]) {
                    cgnatIP = ip
                }
            }
            cur = ifa.ifa_next
        }
        return Status(
            connected: cgnatIP != nil,
            ip: cgnatIP,
            interfaces: utunNames.sorted()
        )
    }

    private static func ipv4String(_ sa: UnsafePointer<sockaddr>) -> String? {
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        return sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
            var addr = sin.pointee.sin_addr
            return inet_ntop(AF_INET, &addr, &buf, socklen_t(buf.count))
        }.map { String(cString: $0) }
    }
}
