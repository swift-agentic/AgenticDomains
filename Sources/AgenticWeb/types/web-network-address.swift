import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// An IP address as the network sees it, for the private-network guard.
///
/// Hosts are parsed the way the system resolver parses them, so every
/// spelling of an address is recognized: `127.1`, `2130706433`, `0x7f.1`,
/// `[::ffff:127.0.0.1]`, a trailing dot. A guard that checks only dotted
/// quads lets those through to the same address.
public enum WebNetworkAddress: Sendable, Hashable, CustomStringConvertible {
    /// Host byte order.
    case v4(UInt32)
    /// 16 bytes.
    case v6([UInt8])

    /// `host` when it is an address literal in any form `inet_aton` or
    /// `inet_pton` accepts (brackets, a zone and trailing dots stripped).
    public init?(
        literal host: String
    ) {
        var host = host
        while host.hasSuffix(".") {
            host.removeLast()
        }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }

        if host.contains(":") {
            let address = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
            var storage = in6_addr()
            guard address.withCString({ inet_pton(AF_INET6, $0, &storage) }) == 1 else {
                return nil
            }
            self = .v6(withUnsafeBytes(of: &storage) { Array($0) })
            return
        }

        guard !host.isEmpty,
              host.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == "x" || $0 == "X" })
        else {
            return nil
        }

        var storage = in_addr()
        guard host.withCString({ inet_aton($0, &storage) }) == 1 else {
            return nil
        }
        self = .v4(UInt32(bigEndian: storage.s_addr))
    }

    /// Whether this is an ordinary public unicast address. Loopback, private,
    /// link-local, CGNAT, unique-local, multicast, reserved and documentation
    /// ranges are not, and neither is an IPv6 address that embeds a non-public
    /// IPv4 one (mapped, compatible, NAT64, 6to4).
    public var isPublic: Bool {
        switch self {
        case .v4(let value):
            return Self.isPublicV4(value)

        case .v6(let bytes):
            guard bytes.count == 16 else {
                return false
            }

            func v4(at offset: Int) -> UInt32 {
                bytes[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
            }

            let leadingZero = bytes[0..<10].allSatisfy { $0 == 0 }

            // ::ffff:a.b.c.d (mapped) and ::a.b.c.d (compatible, including :: and ::1)
            if leadingZero, (bytes[10] == 0xFF && bytes[11] == 0xFF) || (bytes[10] == 0 && bytes[11] == 0) {
                return Self.isPublicV4(v4(at: 12))
            }
            // 64:ff9b::/96 NAT64
            if bytes[0..<12] == [0x00, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0] {
                return Self.isPublicV4(v4(at: 12))
            }
            // 2002::/16 6to4
            if bytes[0] == 0x20, bytes[1] == 0x02 {
                return Self.isPublicV4(v4(at: 2))
            }
            // 2001::/32 Teredo (embeds an obscured address) and 2001:db8::/32 documentation
            if bytes[0] == 0x20, bytes[1] == 0x01,
               (bytes[2] == 0 && bytes[3] == 0) || (bytes[2] == 0x0D && bytes[3] == 0xB8) {
                return false
            }
            // fc00::/7 unique local, fe80::/10 link-local, fec0::/10 site-local, ff00::/8 multicast
            if bytes[0] & 0xFE == 0xFC || bytes[0] == 0xFE || bytes[0] == 0xFF {
                return false
            }
            // 100::/64 discard
            if bytes[0] == 0x01, bytes[1] == 0, bytes[2..<8].allSatisfy({ $0 == 0 }) {
                return false
            }
            return true
        }
    }

    private static func isPublicV4(
        _ value: UInt32
    ) -> Bool {
        let blocked: [(UInt32, UInt32)] = [
            (0x0000_0000, 8),   // 0.0.0.0/8 this network
            (0x0A00_0000, 8),   // 10/8
            (0x6440_0000, 10),  // 100.64/10 CGNAT
            (0x7F00_0000, 8),   // 127/8 loopback
            (0xA9FE_0000, 16),  // 169.254/16 link-local
            (0xAC10_0000, 12),  // 172.16/12
            (0xC000_0000, 24),  // 192.0.0/24 protocol assignments
            (0xC000_0200, 24),  // 192.0.2/24 documentation
            (0xC058_6300, 24),  // 192.88.99/24 6to4 relay
            (0xC0A8_0000, 16),  // 192.168/16
            (0xC612_0000, 15),  // 198.18/15 benchmarking
            (0xC633_6400, 24),  // 198.51.100/24 documentation
            (0xCB00_7100, 24),  // 203.0.113/24 documentation
            (0xE000_0000, 4),   // 224/4 multicast
            (0xF000_0000, 4),   // 240/4 reserved, broadcast
        ]

        return !blocked.contains { prefix, length in
            let mask: UInt32 = length == 0 ? 0 : ~UInt32(0) << (32 - length)
            return value & mask == prefix
        }
    }

    public var description: String {
        switch self {
        case .v4(let value):
            return "\(value >> 24).\(value >> 16 & 0xFF).\(value >> 8 & 0xFF).\(value & 0xFF)"
        case .v6(let bytes):
            var storage = in6_addr()
            withUnsafeMutableBytes(of: &storage) { $0.copyBytes(from: bytes) }
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &storage, &buffer, socklen_t(buffer.count)) != nil else {
                return "<ipv6>"
            }
            let length = buffer.firstIndex(of: 0) ?? buffer.count
            return String(
                decoding: buffer[..<length].map { UInt8(bitPattern: $0) },
                as: UTF8.self
            )
        }
    }

    /// Every address the system resolver returns for `host`.
    public static func resolve(
        _ host: String
    ) throws -> [WebNetworkAddress] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Darwin)
        hints.ai_socktype = SOCK_STREAM
        #else
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #endif

        var result: UnsafeMutablePointer<addrinfo>?
        let code = getaddrinfo(host, nil, &hints, &result)
        guard code == 0, let first = result else {
            throw WebToolError.transportFailure(
                "Could not resolve \(host): \(String(cString: gai_strerror(code)))"
            )
        }
        defer { freeaddrinfo(first) }

        var addresses: [WebNetworkAddress] = []
        var current: UnsafeMutablePointer<addrinfo>? = first

        while let entry = current {
            if let socket = entry.pointee.ai_addr {
                switch Int32(socket.pointee.sa_family) {
                case AF_INET:
                    socket.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                        addresses.append(.v4(UInt32(bigEndian: $0.pointee.sin_addr.s_addr)))
                    }
                case AF_INET6:
                    socket.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                        var address = $0.pointee.sin6_addr
                        addresses.append(.v6(withUnsafeBytes(of: &address) { Array($0) }))
                    }
                default:
                    break
                }
            }
            current = entry.pointee.ai_next
        }

        return addresses
    }
}
