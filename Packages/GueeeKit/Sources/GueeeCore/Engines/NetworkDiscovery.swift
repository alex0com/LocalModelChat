import Foundation

/// Finds inference servers on the local network: every host of the device's subnet, on the
/// usual ports. Results arrive as they are found.
public enum NetworkDiscovery {
    public enum Event: Sendable, Hashable {
        /// `done` of `total` host/port pairs have been checked.
        case progress(done: Int, total: Int)
        case found(DiscoveredServer)
    }

    /// Host addresses of the subnet that contains `address` (IPv4), without the network and
    /// broadcast addresses and without `address` itself. Prefixes shorter than /24 are narrowed
    /// to the /24 around `address`, so a scan never covers more than 254 hosts.
    public static func hosts(around address: String, prefixLength: Int = 24) -> [String] {
        guard let ip = IPv4(address) else { return [] }
        let prefix = min(32, max(24, prefixLength))
        let hostBits = 32 - prefix
        guard hostBits >= 2 else { return [] }
        let mask: UInt32 = hostBits == 32 ? 0 : ~UInt32(0) << UInt32(hostBits)
        let network = ip.value & mask
        let count = UInt32(1) << UInt32(hostBits)
        var result: [String] = []
        result.reserveCapacity(Int(count) - 2)
        for offset in 1..<(count - 1) {
            let candidate = network + offset
            if candidate != ip.value { result.append(IPv4(value: candidate).description) }
        }
        return result
    }

    /// Checks every host and port, `concurrency` at a time. `isOpen` is a fast reachability test
    /// (the app uses a TCP connect with a short timeout); open ports are then probed over HTTP.
    public static func scan(
        hosts: [String],
        ports: [Int] = LocalDiscovery.defaultPorts,
        concurrency: Int = 48,
        isOpen: @escaping @Sendable (String, Int) async -> Bool,
        http: HTTPClient = URLSessionHTTPClient.shared
    ) -> AsyncStream<Event> {
        let pairs = hosts.flatMap { host in ports.map { (host, $0) } }
        return AsyncStream { continuation in
            let task = Task {
                var done = 0
                var next = 0
                await withTaskGroup(of: DiscoveredServer?.self) { group in
                    func addNext() {
                        guard next < pairs.count else { return }
                        let (host, port) = pairs[next]
                        next += 1
                        group.addTask {
                            guard !Task.isCancelled, await isOpen(host, port) else { return nil }
                            return await LocalDiscovery.probe(host: host, port: port, http: http)
                        }
                    }
                    for _ in 0..<max(1, concurrency) { addNext() }
                    for await server in group {
                        done += 1
                        if let server { continuation.yield(.found(server)) }
                        if done % 16 == 0 || done == pairs.count {
                            continuation.yield(.progress(done: done, total: pairs.count))
                        }
                        if Task.isCancelled { group.cancelAll(); break }
                        addNext()
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// A minimal IPv4 address value.
public struct IPv4: Sendable, Hashable, CustomStringConvertible {
    public var value: UInt32

    public init(value: UInt32) {
        self.value = value
    }

    public init?(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard let byte = UInt8(part) else { return nil }
            value = value << 8 | UInt32(byte)
        }
        self.value = value
    }

    public var description: String {
        "\(value >> 24 & 0xFF).\(value >> 16 & 0xFF).\(value >> 8 & 0xFF).\(value & 0xFF)"
    }

    /// 10/8, 172.16/12, 192.168/16, or 100.64/10 (carrier-grade NAT, used by Tailscale).
    public var isPrivate: Bool {
        let a = value >> 24, b = value >> 16 & 0xFF
        return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 100 && (64...127).contains(b))
    }
}
