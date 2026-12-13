import Foundation
import CryptoKit
import ImageIO

public struct CachedStationResult: Sendable {
    public let stations: [Station]
    public let isFresh: Bool

    public init(stations: [Station], isFresh: Bool) {
        self.stations = stations
        self.isFresh = isFresh
    }
}

public actor StationCache {
    public static let defaultTTL: TimeInterval = 24 * 60 * 60
    public static let maxFaviconBytes = 1_048_576
    public static let maxFaviconDimension = 1024

    private let rootDirectory: URL
    private let countriesDirectory: URL
    private let faviconsDirectory: URL
    private let ttl: TimeInterval
    private let transport: HTTPDataTransport

    public init(
        rootDirectory: URL? = nil,
        ttl: TimeInterval = StationCache.defaultTTL,
        transport: HTTPDataTransport = URLSessionTransport()
    ) {
        let base = rootDirectory ?? Self.defaultCacheDirectory()
        self.rootDirectory = base
        self.countriesDirectory = base.appendingPathComponent("countries", isDirectory: true)
        self.faviconsDirectory = base.appendingPathComponent("favicons/raster-v1", isDirectory: true)
        self.ttl = ttl
        self.transport = transport
        Self.ensureDirectories([base, self.countriesDirectory, self.faviconsDirectory])
    }

    public static func defaultCacheDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return caches.appendingPathComponent("RadioAtlas", isDirectory: true)
    }

    private static func ensureDirectories(_ dirs: [URL]) {
        for dir in dirs {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    // MARK: - World & Country Caches

    public func loadWorld() -> CachedStationResult? {
        let file = rootDirectory.appendingPathComponent("world.json")
        return readStationCache(at: file, maxCount: 500)
    }

    public func saveWorld(_ stations: [Station]) {
        let file = rootDirectory.appendingPathComponent("world.json")
        writeStationCache(Array(stations.prefix(500)), to: file)
    }

    public func loadCountry(code: String) -> CachedStationResult? {
        let upper = code.uppercased()
        guard upper.range(of: #"^[A-Z]{2}$"#, options: .regularExpression) != nil else { return nil }
        let file = countriesDirectory.appendingPathComponent("\(upper).json")
        guard let cached = readStationCache(at: file, maxCount: 25) else { return nil }
        guard cached.stations.allSatisfy({ $0.countryCode == upper }) else { return nil }
        return cached
    }

    public func saveCountry(code: String, stations: [Station]) {
        let upper = code.uppercased()
        guard upper.range(of: #"^[A-Z]{2}$"#, options: .regularExpression) != nil else { return }
        let matching = stations.filter { $0.countryCode == upper }
        let file = countriesDirectory.appendingPathComponent("\(upper).json")
        writeStationCache(Array(matching.prefix(25)), to: file)
    }

    public func clearAll() {
        try? FileManager.default.removeItem(at: rootDirectory)
        Self.ensureDirectories([rootDirectory, countriesDirectory, faviconsDirectory])
    }

    private func readStationCache(at url: URL, maxCount: Int) -> CachedStationResult? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int,
              size > 0, size <= RadioBrowserNormalizer.maxResponseBytes,
              let data = try? Data(contentsOf: url),
              let stations = try? JSONDecoder().decode([Station].self, from: data),
              !stations.isEmpty, stations.count <= maxCount else {
            return nil
        }
        let modified = (attrs[.modificationDate] as? Date) ?? .distantPast
        let fresh = Date().timeIntervalSince(modified) < ttl
        return CachedStationResult(stations: stations, isFresh: fresh)
    }

    private func writeStationCache(_ stations: [Station], to url: URL) {
        guard !stations.isEmpty,
              let data = try? JSONEncoder().encode(stations),
              data.count <= RadioBrowserNormalizer.maxResponseBytes else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Validated Favicon Cache

    public func cachedOrFetchFavicon(urlString: String, allowFakeIP: Bool = false) async -> Data? {
        guard !urlString.isEmpty else { return nil }
        let key = sha256Hex(urlString)
        let target = faviconsDirectory.appendingPathComponent(key)

        if let existing = try? Data(contentsOf: target),
           Self.isValidRasterArtwork(existing) {
            return existing
        }

        guard let validatedURL = try? await DestinationValidator.validatePublicDestination(
            urlString,
            allowFakeIP: allowFakeIP
        ) else {
            return nil
        }

        var request = URLRequest(url: validatedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue(RadioBrowserClient.userAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await transport.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 else {
            return nil
        }

        if let finalURL = http.url, finalURL != validatedURL {
            guard (try? await DestinationValidator.validatePublicDestination(
                finalURL.absoluteString,
                allowFakeIP: allowFakeIP
            )) != nil else {
                return nil
            }
        }

        guard Self.isValidRasterArtwork(data) else { return nil }
        try? data.write(to: target, options: .atomic)
        return data
    }

    public static func isValidRasterArtwork(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= maxFaviconBytes else { return false }
        let isPNG = data.count >= 8 && data.prefix(8).elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let isJPEG = data.count >= 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF
        guard isPNG || isJPEG else { return false }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) >= 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, width <= maxFaviconDimension,
              height > 0, height <= maxFaviconDimension else {
            return false
        }
        return true
    }

    private func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
