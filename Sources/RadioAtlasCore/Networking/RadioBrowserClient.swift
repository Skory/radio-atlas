import Foundation
import Darwin

public enum RadioBrowserError: Error, LocalizedError, Sendable {
    case emptyQuery
    case queryTooLong
    case invalidCountryCode
    case responseTooLarge
    case invalidPayload
    case serviceUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "Search text is empty"
        case .queryTooLong:
            return "Search text is too long"
        case .invalidCountryCode:
            return "Country code must contain two letters"
        case .responseTooLarge:
            return "Station response exceeded size limit"
        case .invalidPayload:
            return "Station data was not valid"
        case .serviceUnavailable(let detail):
            return detail.isEmpty ? "Radio Browser is unavailable. Try again shortly." : detail
        }
    }
}

public protocol HTTPDataTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

public struct URLSessionTransport: HTTPDataTransport {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 45
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

/// Raw Radio Browser JSON station record decoded strictly at the network boundary.
public struct RawRadioBrowserStation: Decodable, Sendable {
    public let stationuuid: String?
    public let name: String?
    public let url: String?
    public let url_resolved: String?
    public let homepage: String?
    public let favicon: String?
    public let country: String?
    public let countrycode: String?
    public let state: String?
    public let language: String?
    public let tags: String?
    public let codec: String?
    public let bitrate: FlexibleInt?
    public let votes: FlexibleInt?
    public let clickcount: FlexibleInt?
    public let geo_lat: FlexibleDouble?
    public let geo_long: FlexibleDouble?
}

public struct FlexibleInt: Decodable, Sendable {
    public let value: Int?
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Int.self) {
            value = v
        } else if let d = try? c.decode(Double.self), d.isFinite {
            value = Int(d.rounded())
        } else if let s = try? c.decode(String.self), let d = Double(s), d.isFinite {
            value = Int(d.rounded())
        } else {
            value = nil
        }
    }
}

public struct FlexibleDouble: Decodable, Sendable {
    public let value: Double?
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self), d.isFinite {
            value = d
        } else if let s = try? c.decode(String.self), let d = Double(s), d.isFinite {
            value = d
        } else {
            value = nil
        }
    }
}

public enum RadioBrowserNormalizer {
    public static let maxResponseBytes = 4_194_304
    public static let maxRecordsPerResponse = 500

    public static func decodeAndNormalize(_ data: Data, maxRecords: Int = maxRecordsPerResponse) throws -> [Station] {
        guard data.count <= maxResponseBytes else {
            throw RadioBrowserError.responseTooLarge
        }
        let decoded: [RawRadioBrowserStation]
        do {
            decoded = try JSONDecoder().decode([RawRadioBrowserStation].self, from: data)
        } catch {
            throw RadioBrowserError.invalidPayload
        }
        let cappedLimit = min(maxRecords, maxRecordsPerResponse)
        var output: [Station] = []
        output.reserveCapacity(min(decoded.count, cappedLimit))
        var seen = Set<String>()

        for raw in decoded.prefix(cappedLimit) {
            let uuid = TextSanitizer.compact(raw.stationuuid, limit: 64)
            guard !uuid.isEmpty, !seen.contains(uuid) else { continue }

            let resolvedURL = TextSanitizer.compact(raw.url_resolved, limit: 2048)
            let fallbackURL = TextSanitizer.compact(raw.url, limit: 2048)
            let chosenURL = resolvedURL.isEmpty ? fallbackURL : resolvedURL
            let lowerURL = chosenURL.lowercased()
            guard lowerURL.hasPrefix("http://") || lowerURL.hasPrefix("https://") else { continue }

            let lat = raw.geo_lat?.value
            let lon = raw.geo_long?.value
            if let lat, !(-90.0...90.0).contains(lat) { continue }
            if let lon, !(-180.0...180.0).contains(lon) { continue }
            // Keep pair only if both present; otherwise both nil so country fallback triggers cleanly.
            let finalLat: Double? = (lat != nil && lon != nil) ? lat : nil
            let finalLon: Double? = (lat != nil && lon != nil) ? lon : nil

            let name = TextSanitizer.clean(raw.name, limit: 160)
            let countryCode = TextSanitizer.clean(raw.countrycode, limit: 2).uppercased()

            seen.insert(uuid)
            output.append(Station(
                uuid: uuid,
                name: name.isEmpty ? "Unknown station" : name,
                url: chosenURL,
                homepage: TextSanitizer.compact(raw.homepage, limit: 2048),
                favicon: TextSanitizer.compact(raw.favicon, limit: 2048),
                country: TextSanitizer.clean(raw.country, limit: 100),
                countryCode: countryCode,
                state: TextSanitizer.clean(raw.state, limit: 100),
                language: TextSanitizer.clean(raw.language, limit: 120),
                tags: TextSanitizer.clean(raw.tags, limit: 500),
                codec: TextSanitizer.clean(raw.codec, limit: 32),
                bitrate: max(0, raw.bitrate?.value ?? 0),
                votes: max(0, raw.votes?.value ?? 0),
                clicks: max(0, raw.clickcount?.value ?? 0),
                latitude: finalLat,
                longitude: finalLon,
                estimatedLocation: false
            ))
        }
        return output
    }
}

public actor RadioBrowserClient {
    public static let userAgent = "Radio Atlas/1.0.0 (macOS; https://github.com/Skory/radio-atlas)"
    public static let fallbackMirrors: [String] = [
        "https://de1.api.radio-browser.info",
        "https://de2.api.radio-browser.info",
        "https://fi1.api.radio-browser.info",
        "https://all.api.radio-browser.info"
    ]

    private let transport: HTTPDataTransport
    private var discoveredMirrors: [String]
    private var inFlightTasks: [String: Task<[Station], Error>] = [:]
    private let retriesPerMirror: Int

    public init(
        transport: HTTPDataTransport = URLSessionTransport(),
        mirrors: [String]? = nil,
        retriesPerMirror: Int = 3
    ) {
        self.transport = transport
        self.discoveredMirrors = mirrors ?? []
        self.retriesPerMirror = max(1, retriesPerMirror)
    }

    private func loadMirrors() async -> [String] {
        if !discoveredMirrors.isEmpty {
            return discoveredMirrors
        }
        let resolved = await Self.discoverMirrorsFromDNS()
        if !resolved.isEmpty {
            discoveredMirrors = resolved.shuffled()
        } else {
            discoveredMirrors = Self.fallbackMirrors.shuffled()
        }
        return discoveredMirrors
    }

    private static func discoverMirrorsFromDNS() async -> [String] {
        await Task.detached(priority: .utility) {
            var hints = addrinfo()
            hints.ai_socktype = SOCK_STREAM
            hints.ai_family = AF_INET
            var resultPtr: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo("all.api.radio-browser.info", nil, &hints, &resultPtr) == 0,
                  let first = resultPtr else {
                return []
            }
            defer { freeaddrinfo(first) }

            var hosts: [String] = []
            var seen = Set<String>()
            var cursor: UnsafeMutablePointer<addrinfo>? = first
            while let current = cursor {
                if let sa = current.pointee.ai_addr {
                    var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(
                        sa,
                        current.pointee.ai_addrlen,
                        &hostBuffer,
                        socklen_t(hostBuffer.count),
                        nil,
                        0,
                        NI_NAMEREQD
                    ) == 0 {
                        let hostname = String(
                            decoding: hostBuffer.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)),
                            as: UTF8.self
                        )
                        if hostname.hasSuffix(".api.radio-browser.info"),
                           hostname.range(of: #"^[A-Za-z0-9.-]+\.api\.radio-browser\.info$"#, options: .regularExpression) != nil {
                            let base = "https://\(hostname)"
                            if seen.insert(base).inserted {
                                hosts.append(base)
                            }
                        }
                    }
                }
                cursor = current.pointee.ai_next
            }
            return hosts
        }.value
    }

    private func requestStations(
        path: String,
        queryItems: [URLQueryItem],
        maxRecords: Int,
        timeout: TimeInterval
    ) async throws -> [Station] {
        let mirrors = await loadMirrors()
        var lastError: Error = RadioBrowserError.serviceUnavailable("No mirrors available")

        for base in mirrors {
            guard var components = URLComponents(string: base + path) else { continue }
            components.queryItems = queryItems
            guard let url = components.url else { continue }

            for attempt in 0..<retriesPerMirror {
                try Task.checkCancellation()
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
                req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
                req.setValue("application/json", forHTTPHeaderField: "Accept")

                do {
                    let (data, response) = try await transport.data(for: req)
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                        throw RadioBrowserError.serviceUnavailable("HTTP \(code) from \(base)")
                    }
                    return try RadioBrowserNormalizer.decodeAndNormalize(data, maxRecords: maxRecords)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                    if attempt + 1 < retriesPerMirror {
                        try? await Task.sleep(for: .milliseconds(150 * (attempt + 1)))
                    }
                }
            }
        }
        throw lastError
    }

    private func deduplicated(key: String, operation: @escaping @Sendable () async throws -> [Station]) async throws -> [Station] {
        if let existing = inFlightTasks[key] {
            return try await existing.value
        }
        let task = Task<[Station], Error> {
            try await operation()
        }
        inFlightTasks[key] = task
        defer { inFlightTasks[key] = nil }
        return try await task.value
    }

    public func fetchWorld() async throws -> [Station] {
        try await deduplicated(key: "world") {
            try await self.requestStations(
                path: "/json/stations/search",
                queryItems: [
                    URLQueryItem(name: "has_geo_info", value: "true"),
                    URLQueryItem(name: "hidebroken", value: "true"),
                    URLQueryItem(name: "order", value: "clickcount"),
                    URLQueryItem(name: "reverse", value: "true"),
                    URLQueryItem(name: "limit", value: "500")
                ],
                maxRecords: 500,
                timeout: 35
            )
        }
    }

    public func fetchWorldMore() async throws -> [Station] {
        try await requestStations(
            path: "/json/stations/search",
            queryItems: [
                URLQueryItem(name: "hidebroken", value: "true"),
                URLQueryItem(name: "order", value: "random"),
                URLQueryItem(name: "limit", value: "500")
            ],
            maxRecords: 500,
            timeout: 35
        )
    }

    public func fetchCountry(code: String) async throws -> [Station] {
        let upper = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard upper.range(of: #"^[A-Z]{2}$"#, options: .regularExpression) != nil else {
            throw RadioBrowserError.invalidCountryCode
        }
        return try await deduplicated(key: "country:\(upper)") {
            try await self.requestStations(
                path: "/json/stations/bycountrycodeexact/\(upper)",
                queryItems: [
                    URLQueryItem(name: "hidebroken", value: "true"),
                    URLQueryItem(name: "order", value: "clickcount"),
                    URLQueryItem(name: "reverse", value: "true"),
                    URLQueryItem(name: "limit", value: "25")
                ],
                maxRecords: 25,
                timeout: 15
            )
        }
    }

    public func search(query: String, countryLookup: [String: String]) async throws -> [Station] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RadioBrowserError.emptyQuery }
        guard trimmed.count <= 128 else { throw RadioBrowserError.queryTooLong }

        let resolvedCode = countryLookup[trimmed.lowercased()]
        let countryQueryItem = resolvedCode.map { URLQueryItem(name: "countrycode", value: $0) }
            ?? URLQueryItem(name: "country", value: trimmed)

        return try await deduplicated(key: "search:\(trimmed.lowercased())") {
            let common: [URLQueryItem] = [
                URLQueryItem(name: "hidebroken", value: "true"),
                URLQueryItem(name: "order", value: "clickcount"),
                URLQueryItem(name: "reverse", value: "true"),
                URLQueryItem(name: "limit", value: "80")
            ]

            async let byName = self.requestStations(
                path: "/json/stations/search",
                queryItems: [URLQueryItem(name: "name", value: trimmed)] + common,
                maxRecords: 80,
                timeout: 15
            )
            async let byCountry = self.requestStations(
                path: "/json/stations/search",
                queryItems: [countryQueryItem] + common,
                maxRecords: 80,
                timeout: 15
            )
            async let byTag = self.requestStations(
                path: "/json/stations/search",
                queryItems: [URLQueryItem(name: "tag", value: trimmed)] + common,
                maxRecords: 80,
                timeout: 15
            )
            async let byState = self.requestStations(
                path: "/json/stations/search",
                queryItems: [URLQueryItem(name: "state", value: trimmed)] + common,
                maxRecords: 40,
                timeout: 15
            )

            let (nameRows, countryRows, tagRows) = try await (byName, byCountry, byTag)
            // State/city search enriches results without failing the whole search if empty/slow.
            let stateRows = (try? await byState) ?? []
            return StationCatalogOps.combineStations(
                [nameRows, countryRows, tagRows, stateRows],
                maximum: 500,
                replaceDuplicates: false
            )
        }
    }

    public func fetchRandom(excluding excludedUUIDs: Set<String>) async throws -> [Station] {
        let stations = try await requestStations(
            path: "/json/stations/search",
            queryItems: [
                URLQueryItem(name: "hidebroken", value: "true"),
                URLQueryItem(name: "order", value: "random"),
                URLQueryItem(name: "limit", value: "60")
            ],
            maxRecords: 60,
            timeout: 15
        )
        let mappable = stations.filter { station in
            station.coordinate != nil ||
                station.countryCode.range(of: #"^[A-Z]{2}$"#, options: .regularExpression) != nil
        }
        let fresh = mappable.filter { !excludedUUIDs.contains($0.uuid) }
        let pool = fresh.isEmpty ? mappable : fresh
        return pool.shuffled()
    }

    public func resolveStations(uuids: [String]) async throws -> [Station] {
        let validUUIDs = uuids.filter {
            $0.range(of: #"^[0-9A-Fa-f-]{20,64}$"#, options: .regularExpression) != nil
        }
        guard !validUUIDs.isEmpty else { return [] }

        var batches: [[String]] = []
        var current: [String] = []
        var currentLength = 0
        for id in validUUIDs {
            let added = id.count + (current.isEmpty ? 0 : 1)
            if currentLength + added > 3800, !current.isEmpty {
                batches.append(current)
                current = [id]
                currentLength = id.count
            } else {
                current.append(id)
                currentLength += added
            }
        }
        if !current.isEmpty { batches.append(current) }

        var resolved: [Station] = []
        for batch in batches {
            let csv = batch.joined(separator: ",")
            let rows = try await requestStations(
                path: "/json/stations/byuuid",
                queryItems: [URLQueryItem(name: "uuids", value: csv)],
                maxRecords: batch.count,
                timeout: 15
            )
            resolved.append(contentsOf: rows)
        }
        return resolved
    }

    public func reportStationClick(uuid: String) async {
        guard uuid.range(of: #"^[0-9A-Fa-f-]{20,64}$"#, options: .regularExpression) != nil else { return }
        let mirrors = await loadMirrors()
        guard let base = mirrors.first,
              let url = URL(string: "\(base)/json/url/\(uuid)") else { return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        _ = try? await transport.data(for: req)
    }
}
