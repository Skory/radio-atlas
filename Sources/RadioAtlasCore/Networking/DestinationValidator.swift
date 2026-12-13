import Foundation
import Darwin

public enum DestinationValidationError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case unsupportedScheme(String)
    case credentialsNotAllowed
    case invalidHost
    case nonPublicDestination(String)
    case dnsLookupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid station URL"
        case .unsupportedScheme(let scheme):
            return "Unsupported URL scheme: \(scheme)"
        case .credentialsNotAllowed:
            return "URLs containing credentials are not allowed"
        case .invalidHost:
            return "Invalid hostname"
        case .nonPublicDestination(let host):
            return "Blocked private or local destination: \(host)"
        case .dnsLookupFailed(let host):
            return "Could not resolve host: \(host)"
        }
    }
}

public enum DestinationValidator {
    /// Fast synchronous syntax validation suitable for filtering catalogs and URLs.
    public static func validateURLSyntax(_ rawURL: String) throws -> URL {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\r"),
              !trimmed.contains("\n"),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased() else {
            throw DestinationValidationError.invalidURL
        }
        guard scheme == "http" || scheme == "https" else {
            throw DestinationValidationError.unsupportedScheme(scheme)
        }
        if components.user != nil || components.password != nil {
            throw DestinationValidationError.credentialsNotAllowed
        }
        guard let host = components.host, !host.isEmpty else {
            throw DestinationValidationError.invalidHost
        }
        if host.contains("%") || host.contains("\\") || host.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            throw DestinationValidationError.invalidHost
        }
        if let port = components.port, !(1...65535).contains(port) {
            throw DestinationValidationError.invalidURL
        }
        // Reject obvious literal localhost/local hostnames immediately.
        let lowerHost = host.lowercased()
        if lowerHost == "localhost" || lowerHost.hasSuffix(".localhost") {
            throw DestinationValidationError.nonPublicDestination(host)
        }
        guard let url = components.url else {
            throw DestinationValidationError.invalidURL
        }
        return url
    }

    /// Validates an IPv4 address (4 bytes in network byte order) as publicly routable.
    public static func isPublicIPv4(_ octets: (UInt8, UInt8, UInt8, UInt8), allowFakeIP: Bool = false) -> Bool {
        let (a, b, c, _) = octets
        if a == 0 { return false }                             // 0.0.0.0/8
        if a == 10 { return false }                            // 10.0.0.0/8
        if a == 100 && (b >= 64 && b <= 127) { return false }  // 100.64.0.0/10 CGNAT
        if a == 127 { return false }                           // 127.0.0.0/8 loopback
        if a == 169 && b == 254 { return false }               // 169.254.0.0/16 link-local
        if a == 172 && (b >= 16 && b <= 31) { return false }   // 172.16.0.0/12
        if a == 192 && b == 0 && c == 0 { return false }       // 192.0.0.0/24
        if a == 192 && b == 0 && c == 2 { return false }       // 192.0.2.0/24 TEST-NET-1
        if a == 192 && b == 168 { return false }               // 192.168.0.0/16
        if a == 198 && (b == 18 || b == 19) {                  // 198.18.0.0/15 benchmark / fake-IP
            return allowFakeIP
        }
        if a == 198 && b == 51 && c == 100 { return false }    // 198.51.100.0/24 TEST-NET-2
        if a == 203 && b == 0 && c == 113 { return false }     // 203.0.113.0/24 TEST-NET-3
        if a >= 224 { return false }                           // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved
        return true
    }

    /// Validates an IPv6 address (16 bytes) as publicly routable and checks embedded IPv4 addresses.
    public static func isPublicIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        let isAllZero = bytes.allSatisfy { $0 == 0 }
        if isAllZero { return false } // ::
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return false } // ::1 loopback
        if bytes[0] == 0xFF { return false } // ff00::/8 multicast
        if (bytes[0] & 0xFE) == 0xFC { return false } // fc00::/7 ULA
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false } // fe80::/10 link-local
        if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8 {
            return false // 2001:db8::/32 documentation
        }
        // IPv4-mapped ::ffff:0:0/96
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            return isPublicIPv4((bytes[12], bytes[13], bytes[14], bytes[15]), allowFakeIP: false)
        }
        // IPv4-compatible ::/96
        if bytes[0..<12].allSatisfy({ $0 == 0 }) {
            return isPublicIPv4((bytes[12], bytes[13], bytes[14], bytes[15]), allowFakeIP: false)
        }
        // NAT64 well-known prefix 64:ff9b::/96
        if bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B &&
            bytes[4..<12].allSatisfy({ $0 == 0 }) {
            return isPublicIPv4((bytes[12], bytes[13], bytes[14], bytes[15]), allowFakeIP: false)
        }
        // 6to4 2002::/16 embeds IPv4 in bytes 2..5
        if bytes[0] == 0x20 && bytes[1] == 0x02 {
            return isPublicIPv4((bytes[2], bytes[3], bytes[4], bytes[5]), allowFakeIP: false)
        }
        return true
    }

    /// Checks a literal IP string (IPv4 or IPv6). Returns nil if the string is a hostname, not an IP literal.
    public static func isPublicIPLiteral(_ host: String, allowFakeIP: Bool = false) -> Bool? {
        let stripped = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        var addr4 = in_addr()
        if inet_pton(AF_INET, stripped, &addr4) == 1 {
            let value = UInt32(bigEndian: addr4.s_addr)
            let octets = (
                UInt8((value >> 24) & 0xFF),
                UInt8((value >> 16) & 0xFF),
                UInt8((value >> 8) & 0xFF),
                UInt8(value & 0xFF)
            )
            return isPublicIPv4(octets, allowFakeIP: allowFakeIP)
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, stripped, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            return isPublicIPv6(bytes)
        }
        return nil
    }

    /// Validates URL syntax and resolves DNS off the main actor to ensure every resolved IP is public.
    public static func validatePublicDestination(_ rawURL: String, allowFakeIP: Bool = false) async throws -> URL {
        let url = try validateURLSyntax(rawURL)
        guard let host = url.host else { throw DestinationValidationError.invalidHost }

        if let literalResult = isPublicIPLiteral(host, allowFakeIP: allowFakeIP) {
            guard literalResult else {
                throw DestinationValidationError.nonPublicDestination(host)
            }
            return url
        }

        let resolvedPublic: Result<Void, DestinationValidationError> = await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_socktype = SOCK_STREAM
            hints.ai_family = AF_UNSPEC
            var resultPtr: UnsafeMutablePointer<addrinfo>?
            let status = getaddrinfo(host, nil, &hints, &resultPtr)
            guard status == 0, let first = resultPtr else {
                return .failure(.dnsLookupFailed(host))
            }
            defer { freeaddrinfo(first) }

            var checked = 0
            var cursor: UnsafeMutablePointer<addrinfo>? = first
            while let current = cursor {
                if checked >= 16 { break }
                if let sa = current.pointee.ai_addr {
                    if current.pointee.ai_family == AF_INET {
                        let sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                        let value = UInt32(bigEndian: sin.sin_addr.s_addr)
                        let octets = (
                            UInt8((value >> 24) & 0xFF),
                            UInt8((value >> 16) & 0xFF),
                            UInt8((value >> 8) & 0xFF),
                            UInt8(value & 0xFF)
                        )
                        checked += 1
                        if !isPublicIPv4(octets, allowFakeIP: allowFakeIP) {
                            return .failure(.nonPublicDestination(host))
                        }
                    } else if current.pointee.ai_family == AF_INET6 {
                        var sin6 = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                        let bytes = withUnsafeBytes(of: &sin6.sin6_addr) { Array($0) }
                        checked += 1
                        if !isPublicIPv6(bytes) {
                            return .failure(.nonPublicDestination(host))
                        }
                    }
                }
                cursor = current.pointee.ai_next
            }
            return checked > 0 ? .success(()) : .failure(.dnsLookupFailed(host))
        }.value

        switch resolvedPublic {
        case .success:
            return url
        case .failure(let error):
            throw error
        }
    }
}
