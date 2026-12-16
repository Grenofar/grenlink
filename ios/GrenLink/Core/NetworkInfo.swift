import Darwin
import Foundation

/// L'adresse du téléphone sur le Wi-Fi, et les voisins à interroger.
enum NetworkInfo {
    struct Interface {
        var address: UInt32
        var mask: UInt32

        var addressString: String { NetworkInfo.string(address) }

        /// Les adresses du même réseau, la nôtre exclue. Un réseau plus grand
        /// qu'un /24 est ramené au /24 du téléphone : c'est là qu'est la
        /// maison, et 65 000 adresses prendraient des minutes.
        var neighbours: [String] {
            let prefix = mask.nonzeroBitCount
            let (base, count): (UInt32, UInt32) = prefix >= 24
                ? (address & mask, ~mask)
                : (address & 0xFFFF_FF00, 255)
            guard count >= 2 else { return [] }
            return (1..<count).map { base + $0 }.filter { $0 != address }.map(NetworkInfo.string)
        }
    }

    static func string(_ a: UInt32) -> String {
        "\(a >> 24 & 255).\(a >> 16 & 255).\(a >> 8 & 255).\(a & 255)"
    }

    /// L'interface Wi-Fi (en0) d'abord, puis un autre réseau local (partage
    /// de connexion, câble). Jamais le réseau cellulaire.
    static func wifi() -> Interface? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var best: (Interface, Int)?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cursor {
            defer { cursor = ptr.pointee.ifa_next }
            let entry = ptr.pointee
            guard let sa = entry.ifa_addr, let nm = entry.ifa_netmask,
                  sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = entry.ifa_flags
            guard flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            let rank: Int
            if name == "en0" { rank = 0 } else if name.hasPrefix("en") { rank = 1 } else if name.hasPrefix("bridge") { rank = 2 } else { continue }
            let address = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = nm.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            if address >> 16 == 0xA9FE { continue } // 169.254 : pas de vrai réseau
            if best == nil || rank < best!.1 {
                best = (Interface(address: address, mask: mask), rank)
            }
        }
        return best?.0
    }
}
