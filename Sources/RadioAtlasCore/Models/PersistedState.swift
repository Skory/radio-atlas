import Foundation

public enum AppAppearance: String, Codable, CaseIterable, Sendable, Identifiable {
    case system
    case dark
    case light

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

public struct PersistedState: Codable, Equatable, Sendable {
    public static let maxFavorites = 500
    public static let maxRecent = 30
    public static let defaultVolume = 70
    public static let maxFileBytes = 4_194_304

    public var favorites: [Station]
    public var recent: [Station]
    public var volume: Int
    public var isMuted: Bool
    public var output: String
    public var lastStationUUID: String
    public var allowFakeIp: Bool
    public var showMenuBarPlayer: Bool
    public var enableNotifications: Bool
    public var enableGlobalHotkeys: Bool
    public var appearance: AppAppearance

    public init(
        favorites: [Station] = [],
        recent: [Station] = [],
        volume: Int = PersistedState.defaultVolume,
        isMuted: Bool = false,
        output: String = "",
        lastStationUUID: String = "",
        allowFakeIp: Bool = false,
        showMenuBarPlayer: Bool = true,
        enableNotifications: Bool = false,
        enableGlobalHotkeys: Bool = true,
        appearance: AppAppearance = .dark
    ) {
        self.favorites = Array(favorites.prefix(Self.maxFavorites))
        self.recent = Array(recent.prefix(Self.maxRecent))
        self.volume = min(100, max(0, volume))
        self.isMuted = isMuted
        self.output = output
        self.lastStationUUID = lastStationUUID
        self.allowFakeIp = allowFakeIp
        self.showMenuBarPlayer = showMenuBarPlayer
        self.enableNotifications = enableNotifications
        self.enableGlobalHotkeys = enableGlobalHotkeys
        self.appearance = appearance
    }

    enum CodingKeys: String, CodingKey {
        case favorites, recent, volume, isMuted, output
        case lastStationUUID, allowFakeIp, showMenuBarPlayer
        case enableNotifications, enableGlobalHotkeys, appearance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedFavorites = try c.decode([Station].self, forKey: .favorites)
        let decodedRecent = try c.decode([Station].self, forKey: .recent)
        guard decodedFavorites.count <= Self.maxFavorites,
              decodedRecent.count <= Self.maxRecent else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: c.codingPath, debugDescription: "Saved state exceeds maximum station counts")
            )
        }
        let decodedVolume = try c.decodeIfPresent(Int.self, forKey: .volume) ?? Self.defaultVolume
        guard (0...100).contains(decodedVolume) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: c.codingPath, debugDescription: "Saved volume out of bounds")
            )
        }
        self.favorites = decodedFavorites
        self.recent = decodedRecent
        self.volume = decodedVolume
        self.isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        self.output = try c.decodeIfPresent(String.self, forKey: .output) ?? ""
        self.lastStationUUID = try c.decodeIfPresent(String.self, forKey: .lastStationUUID) ?? ""
        self.allowFakeIp = try c.decodeIfPresent(Bool.self, forKey: .allowFakeIp) ?? false
        self.showMenuBarPlayer = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarPlayer) ?? true
        self.enableNotifications = try c.decodeIfPresent(Bool.self, forKey: .enableNotifications) ?? false
        self.enableGlobalHotkeys = try c.decodeIfPresent(Bool.self, forKey: .enableGlobalHotkeys) ?? true
        self.appearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .dark
    }
}
