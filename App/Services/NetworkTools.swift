import Foundation
import GueeeCore
import Network

/// The device's own network addresses and a fast TCP port check, for LAN discovery.
enum NetworkTools {
    struct InterfaceAddress: Hashable {
        var name: String
        var address: String
        var prefixLength: Int
    }

    /// IPv4 addresses of active interfaces, Wi-Fi (`en0`) first. Loopback and cellular are skipped.
    static func localIPv4Addresses() -> [InterfaceAddress] {
        var result: [InterfaceAddress] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(pointer) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = entry.pointee
            let flags = Int32(interface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") || name.hasPrefix("utun") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            var prefix = 24
            if let mask = interface.ifa_netmask {
                var maskHost = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(mask, socklen_t(mask.pointee.sa_len), &maskHost, socklen_t(maskHost.count), nil, 0, NI_NUMERICHOST) == 0,
                   let value = IPv4(String(cString: maskHost))?.value {
                    prefix = value.nonzeroBitCount
                }
            }
            let address = String(cString: host)
            guard IPv4(address)?.isPrivate == true else { continue }
            result.append(InterfaceAddress(name: name, address: address, prefixLength: prefix))
        }
        return result.sorted { lhs, rhs in
            if lhs.name == "en0" { return rhs.name != "en0" }
            if rhs.name == "en0" { return false }
            return lhs.name < rhs.name
        }
    }

    /// Whether a TCP connection to `host:port` opens within `timeout` seconds.
    static func isPortOpen(host: String, port: Int, timeout: TimeInterval = 0.6) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let box = OnceBox()
        return await withCheckedContinuation { continuation in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if box.claim() { continuation.resume(returning: true) }
                    connection.cancel()
                case .failed, .waiting:
                    if box.claim() { continuation.resume(returning: false) }
                    connection.cancel()
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if box.claim() { continuation.resume(returning: false) }
                connection.cancel()
            }
        }
    }

    /// Resumes a continuation exactly once.
    private final class OnceBox: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.withLock {
                if done { return false }
                done = true
                return true
            }
        }
    }
}
