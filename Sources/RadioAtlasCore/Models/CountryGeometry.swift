import Foundation

public struct LonLatPoint: Hashable, Sendable {
    public let longitude: Double
    public let latitude: Double

    public init(longitude: Double, latitude: Double) {
        self.longitude = longitude
        self.latitude = latitude
    }
}

public struct CountryPolygon: Hashable, Sendable {
    public let exterior: [LonLatPoint]
    public let holes: [[LonLatPoint]]

    public init(exterior: [LonLatPoint], holes: [[LonLatPoint]] = []) {
        self.exterior = exterior
        self.holes = holes
    }
}

public struct CountryFeature: Hashable, Sendable, Identifiable {
    public var id: String { "\(code)-\(name)" }
    public let name: String
    public let code: String
    public let polygons: [CountryPolygon]

    public init(name: String, code: String, polygons: [CountryPolygon]) {
        self.name = name
        self.code = code.uppercased()
        self.polygons = polygons
    }
}

public enum RadioAtlasResources {
    public static func url(forResource name: String, withExtension ext: String?) -> URL? {
        if let mainURL = Bundle.main.url(forResource: name, withExtension: ext) {
            return mainURL
        }
        #if SWIFT_PACKAGE
        if let moduleURL = Bundle.module.url(forResource: name, withExtension: ext) {
            return moduleURL
        }
        #endif
        if let resourceRoot = Bundle.main.resourceURL {
            let filename = ext.map { "\(name).\($0)" } ?? name
            let direct = resourceRoot.appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
            let nested = resourceRoot
                .appendingPathComponent("RadioAtlas_RadioAtlasCore.bundle")
                .appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: nested.path) {
                return nested
            }
        }
        return nil
    }
}

public struct CountryAtlas: Sendable {
    public let features: [CountryFeature]
    public let searchLookup: [String: String]
    public let nameByCode: [String: String]

    public init(features: [CountryFeature], searchLookup: [String: String]) {
        self.features = features
        self.searchLookup = searchLookup
        var map: [String: String] = [:]
        for feature in features where !feature.code.isEmpty && feature.code != "-99" {
            if map[feature.code] == nil {
                map[feature.code] = feature.name
            }
        }
        self.nameByCode = map
    }

    public static func loadBundled() throws -> CountryAtlas {
        guard let countriesURL = RadioAtlasResources.url(forResource: "countries", withExtension: "json") else {
            throw AtlasLoadError.missingResource("countries.json")
        }
        let countriesData = try Data(contentsOf: countriesURL)
        let features = try parseGeoJSON(countriesData)

        let lookup: [String: String]
        if let searchURL = RadioAtlasResources.url(forResource: "country-search", withExtension: "json"),
           let searchData = try? Data(contentsOf: searchURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: searchData) {
            lookup = decoded
        } else {
            lookup = [:]
        }
        return CountryAtlas(features: features, searchLookup: lookup)
    }

    public static func parseGeoJSON(_ data: Data) throws -> [CountryFeature] {
        let collection = try JSONDecoder().decode(RawFeatureCollection.self, from: data)
        var features: [CountryFeature] = []
        features.reserveCapacity(collection.features.count)

        for raw in collection.features {
            let code = (raw.properties.code ?? "").uppercased()
            let name = raw.properties.name ?? code
            let polygons = raw.geometry.toCountryPolygons()
            if !polygons.isEmpty {
                features.append(CountryFeature(name: name, code: code, polygons: polygons))
            }
        }
        return features
    }

    public func countryName(for code: String) -> String {
        let upper = code.uppercased()
        return nameByCode[upper] ?? upper
    }

    public func resolveCountryCode(for query: String) -> String? {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        return searchLookup[normalized]
    }
}

public enum AtlasLoadError: Error, LocalizedError {
    case missingResource(String)

    public var errorDescription: String? {
        switch self {
        case .missingResource(let name):
            return "Map resource \(name) could not be loaded"
        }
    }
}

private struct RawFeatureCollection: Decodable {
    let features: [RawFeature]
}

private struct RawFeature: Decodable {
    let properties: RawProperties
    let geometry: RawGeometry
}

private struct RawProperties: Decodable {
    let name: String?
    let code: String?
}

private struct RawGeometry: Decodable {
    let type: String
    let polygons: [[[[Double]]]]

    enum CodingKeys: String, CodingKey {
        case type, coordinates
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        if type == "Polygon" {
            let rings = try container.decode([[[Double]]].self, forKey: .coordinates)
            polygons = [rings]
        } else if type == "MultiPolygon" {
            polygons = try container.decode([[[[Double]]]].self, forKey: .coordinates)
        } else {
            polygons = []
        }
    }

    func toCountryPolygons() -> [CountryPolygon] {
        var result: [CountryPolygon] = []
        for rawPolygon in polygons {
            guard let rawExterior = rawPolygon.first else { continue }
            let exterior = Self.convertRing(rawExterior)
            guard exterior.count >= 3 else { continue }
            let holes = rawPolygon.dropFirst().map(Self.convertRing).filter { $0.count >= 3 }
            result.append(CountryPolygon(exterior: exterior, holes: holes))
        }
        return result
    }

    private static func convertRing(_ ring: [[Double]]) -> [LonLatPoint] {
        ring.compactMap { pair in
            guard pair.count >= 2, pair[0].isFinite, pair[1].isFinite else { return nil }
            return LonLatPoint(longitude: pair[0], latitude: pair[1])
        }
    }
}
