import Foundation

public struct GeoCoordinate: Codable, Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init?(latitude: Double, longitude: Double) {
        guard latitude.isFinite, longitude.isFinite,
              (-90.0...90.0).contains(latitude),
              (-180.0...180.0).contains(longitude) else {
            return nil
        }
        self.latitude = latitude
        self.longitude = longitude
    }
}

public enum TextSanitizer {
    public static func clean(_ value: String?, limit: Int? = nil) -> String {
        guard let value, !value.isEmpty else { return "" }
        var output = String()
        output.reserveCapacity(min(value.count, limit ?? value.count))
        var lastWasSpace = true

        for scalar in value.unicodeScalars {
            let v = scalar.value
            // Strip C0/C1 control, soft hyphen, zero-width, bidi control, BOM
            if v <= 0x1F || (v >= 0x7F && v <= 0x9F) || v == 0xAD ||
                (v >= 0x200B && v <= 0x200F) ||
                (v >= 0x202A && v <= 0x202E) ||
                (v >= 0x2060 && v <= 0x2069) ||
                v == 0xFEFF {
                if v == 0x09 || v == 0x0A || v == 0x0D {
                    if !lastWasSpace {
                        output.append(" ")
                        lastWasSpace = true
                    }
                }
                continue
            }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !lastWasSpace {
                    output.append(" ")
                    lastWasSpace = true
                }
            } else {
                output.unicodeScalars.append(scalar)
                lastWasSpace = false
            }
        }

        if output.last == " " {
            output.removeLast()
        }
        if let limit, output.count > limit {
            return String(output.prefix(limit)).trimmingCharacters(in: .whitespaces)
        }
        return output
    }

    public static func compact(_ value: String?, limit: Int) -> String {
        guard let value, !value.isEmpty else { return "" }
        let filtered = value.unicodeScalars.filter { scalar in
            scalar.value != 0x09 && scalar.value != 0x0A && scalar.value != 0x0D
        }
        let result = String(String.UnicodeScalarView(filtered)).trimmingCharacters(in: .whitespaces)
        if result.count > limit {
            return String(result.prefix(limit))
        }
        return result
    }
}

public struct Station: Codable, Hashable, Sendable, Identifiable {
    public var id: String { uuid }

    public let uuid: String
    public let name: String
    public let url: String
    public let homepage: String
    public let favicon: String
    public let country: String
    public let countryCode: String
    public let state: String
    public let language: String
    public let tags: String
    public let codec: String
    public let bitrate: Int
    public let votes: Int
    public let clicks: Int
    public let latitude: Double?
    public let longitude: Double?
    public let estimatedLocation: Bool

    public var coordinate: GeoCoordinate? {
        guard let latitude, let longitude else { return nil }
        return GeoCoordinate(latitude: latitude, longitude: longitude)
    }

    public init(
        uuid: String,
        name: String,
        url: String,
        homepage: String = "",
        favicon: String = "",
        country: String = "",
        countryCode: String = "",
        state: String = "",
        language: String = "",
        tags: String = "",
        codec: String = "",
        bitrate: Int = 0,
        votes: Int = 0,
        clicks: Int = 0,
        latitude: Double? = nil,
        longitude: Double? = nil,
        estimatedLocation: Bool = false
    ) {
        self.uuid = uuid
        self.name = name.isEmpty ? "Unknown station" : name
        self.url = url
        self.homepage = homepage
        self.favicon = favicon
        self.country = country
        self.countryCode = countryCode.uppercased()
        self.state = state
        self.language = language
        self.tags = tags
        self.codec = codec
        self.bitrate = max(0, bitrate)
        self.votes = max(0, votes)
        self.clicks = max(0, clicks)
        self.latitude = latitude
        self.longitude = longitude
        self.estimatedLocation = estimatedLocation
    }

    enum CodingKeys: String, CodingKey {
        case uuid, name, url, homepage, favicon, country, countryCode
        case state, language, tags, codec, bitrate, votes, clicks
        case latitude, longitude, estimatedLocation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try container.decode(String.self, forKey: .uuid)
        let rawName = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        name = rawName.isEmpty ? "Unknown station" : rawName
        url = try container.decode(String.self, forKey: .url)
        homepage = try container.decodeIfPresent(String.self, forKey: .homepage) ?? ""
        favicon = try container.decodeIfPresent(String.self, forKey: .favicon) ?? ""
        country = try container.decodeIfPresent(String.self, forKey: .country) ?? ""
        countryCode = (try container.decodeIfPresent(String.self, forKey: .countryCode) ?? "").uppercased()
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? ""
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? ""
        tags = try container.decodeIfPresent(String.self, forKey: .tags) ?? ""
        codec = try container.decodeIfPresent(String.self, forKey: .codec) ?? ""
        bitrate = max(0, try container.decodeIfPresent(Int.self, forKey: .bitrate) ?? 0)
        votes = max(0, try container.decodeIfPresent(Int.self, forKey: .votes) ?? 0)
        clicks = max(0, try container.decodeIfPresent(Int.self, forKey: .clicks) ?? 0)
        latitude = try container.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try container.decodeIfPresent(Double.self, forKey: .longitude)
        estimatedLocation = try container.decodeIfPresent(Bool.self, forKey: .estimatedLocation) ?? false
    }

    public func withEstimatedLocation(_ coordinate: GeoCoordinate) -> Station {
        Station(
            uuid: uuid,
            name: name,
            url: url,
            homepage: homepage,
            favicon: favicon,
            country: country,
            countryCode: countryCode,
            state: state,
            language: language,
            tags: tags,
            codec: codec,
            bitrate: bitrate,
            votes: votes,
            clicks: clicks,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            estimatedLocation: true
        )
    }

    public var isPlayableURL: Bool {
        let lower = url.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return false }
        return !url.contains("\r") && !url.contains("\n")
    }

    public var displayName: String {
        let cleaned = TextSanitizer.clean(name)
        return cleaned.isEmpty ? "Unknown station" : cleaned
    }

    public var metadataSummary: String {
        StationFormatting.stationMeta(self)
    }

    public func detailsLine(tagLimit: Int = 2) -> String {
        StationFormatting.stationDetails(self, tagLimit: tagLimit)
    }
}

public enum StationFormatting {
    private static let trimChars = CharacterSet(charactersIn: "·|,- \t\r\n")

    public static func compactTags(_ tags: String, maximum: Int = 2) -> String {
        let limit = max(1, maximum)
        var output: [String] = []
        for rawPart in tags.split(separator: ",") {
            if output.count >= limit { break }
            let part = TextSanitizer.clean(String(rawPart))
            if !part.isEmpty && !output.contains(part) {
                output.append(part)
            }
        }
        return output.joined(separator: " · ")
    }

    public static func joinParts(_ parts: [String]) -> String {
        var output: [String] = []
        for raw in parts {
            let cleaned = TextSanitizer.clean(raw).trimmingCharacters(in: trimChars)
            if !cleaned.isEmpty && !output.contains(cleaned) {
                output.append(cleaned)
            }
        }
        return output.joined(separator: " · ")
    }

    public static func stationMeta(_ station: Station) -> String {
        joinParts([
            station.countryCode,
            station.codec,
            station.bitrate > 0 ? "\(station.bitrate) kbps" : ""
        ])
    }

    public static func stationDetails(_ station: Station, tagLimit: Int = 2) -> String {
        let tags = compactTags(station.tags, maximum: tagLimit)
        var parts = [stationMeta(station)]
        if !tags.isEmpty {
            parts.append(contentsOf: tags.components(separatedBy: " · "))
        }
        return joinParts(parts)
    }
}

public enum StationCatalogOps {
    public static func indexByUUID(_ stations: [Station], uuid: String) -> Int? {
        guard !uuid.isEmpty else { return nil }
        return stations.firstIndex { $0.uuid == uuid }
    }

    public static func combineStations(
        _ groups: [[Station]],
        maximum: Int = 500,
        replaceDuplicates: Bool
    ) -> [Station] {
        let limit = max(1, maximum)
        var output: [Station] = []
        output.reserveCapacity(min(limit, groups.reduce(0) { $0 + $1.count }))
        var seen: [String: Int] = [:]

        for (groupIndex, rows) in groups.enumerated() {
            for row in rows where !row.uuid.isEmpty {
                if let existingIndex = seen[row.uuid] {
                    if replaceDuplicates && groupIndex > 0 {
                        output[existingIndex] = row
                    }
                    continue
                }
                if output.count >= limit { continue }
                seen[row.uuid] = output.count
                output.append(row)
            }
        }
        return output
    }

    public static func mergeStations(_ primary: [Station], _ secondary: [Station], maximum: Int = 500) -> [Station] {
        combineStations([primary, secondary], maximum: maximum, replaceDuplicates: true)
    }

    public static func prioritizeStations(_ priority: [Station], _ fallback: [Station], maximum: Int = 500) -> [Station] {
        combineStations([priority, fallback], maximum: maximum, replaceDuplicates: false)
    }

    public static func mergeGeoStations(
        primary: [Station],
        secondary: [Station],
        countries: [CountryFeature],
        maximum: Int = 5500
    ) -> [Station] {
        let merged = mergeStations(primary, secondary, maximum: maximum)
        var output: [Station] = []
        output.reserveCapacity(merged.count)
        for station in merged {
            if station.coordinate != nil {
                output.append(station)
            } else if let estimate = GlobeMath.estimatedCountryLocation(
                features: countries,
                code: station.countryCode,
                key: station.uuid
            ) {
                output.append(station.withEstimatedLocation(estimate))
            }
            if output.count >= maximum { break }
        }
        return output
    }

    public static func searchStations(
        _ stations: [Station],
        query: String,
        maximum: Int = 150,
        countryNames: [String: String] = [:]
    ) -> [Station] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return [] }
        let countryCode = countryNames[wanted] ?? ""
        let limit = max(1, maximum)

        var output: [Station] = []
        for station in stations {
            if output.count >= limit { break }
            if !countryCode.isEmpty && station.countryCode.uppercased() == countryCode {
                output.append(station)
                continue
            }
            let fields: [String] = [
                station.name,
                countryCode.isEmpty ? station.country : "",
                countryCode.isEmpty ? station.countryCode : "",
                station.state,
                station.language,
                station.tags,
                station.codec
            ]
            if fields.contains(where: { $0.lowercased().contains(wanted) }) {
                output.append(station)
            }
        }
        return output
    }

    public static func stationsForCountry(_ stations: [Station], code: String, maximum: Int = 150) -> [Station] {
        let wanted = code.uppercased()
        guard !wanted.isEmpty else { return [] }
        let limit = max(1, maximum)
        var output: [Station] = []
        for station in stations {
            if output.count >= limit { break }
            if station.countryCode.uppercased() == wanted {
                output.append(station)
            }
        }
        return output
    }

    public static func stationWindow(from stations: [Station], around uuid: String, maximum: Int = 500) -> [Station] {
        guard let index = indexByUUID(stations, uuid: uuid) else { return [] }
        let limit = min(stations.count, max(1, maximum))
        let before = (limit - 1) / 2
        let start = (index - before + stations.count) % stations.count
        var output: [Station] = []
        output.reserveCapacity(limit)
        for offset in 0..<limit {
            output.append(stations[(start + offset) % stations.count])
        }
        return output
    }
}
