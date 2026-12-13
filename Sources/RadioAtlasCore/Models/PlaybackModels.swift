import Foundation

public enum PlaybackState: Equatable, Sendable {
    case idle
    case loading(Station)
    case playing(Station)
    case paused(Station)
    case stopped(Station?)
    case failed(Station, message: String, detail: String)

    public var station: Station? {
        switch self {
        case .idle:
            return nil
        case .loading(let s), .playing(let s), .paused(let s), .failed(let s, _, _):
            return s
        case .stopped(let s):
            return s
        }
    }

    public var isActiveSession: Bool {
        switch self {
        case .loading, .playing, .paused, .failed:
            return true
        case .idle, .stopped:
            return false
        }
    }

    public var isPlaying: Bool {
        if case .playing = self { return true }
        return false
    }

    public var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    public var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    public var isStopped: Bool {
        if case .stopped = self { return true }
        return false
    }

    public var errorMessage: String? {
        if case .failed(_, let message, _) = self { return message }
        return nil
    }

    public var errorDetail: String? {
        if case .failed(_, _, let detail) = self { return detail }
        return nil
    }
}

public struct PlaybackQueue: Equatable, Sendable {
    public private(set) var stations: [Station]
    public private(set) var currentIndex: Int?

    public init(stations: [Station] = [], currentIndex: Int? = nil) {
        self.stations = stations
        if let idx = currentIndex, stations.indices.contains(idx) {
            self.currentIndex = idx
        } else {
            self.currentIndex = stations.isEmpty ? nil : 0
        }
    }

    public var count: Int { stations.count }
    public var isEmpty: Bool { stations.isEmpty }

    public var currentStation: Station? {
        guard let idx = currentIndex, stations.indices.contains(idx) else { return nil }
        return stations[idx]
    }

    public static func windowed(from catalog: [Station], startingAt station: Station, maximum: Int = 500) -> PlaybackQueue {
        let playable = catalog.filter(\.isPlayableURL)
        let window = StationCatalogOps.stationWindow(from: playable, around: station.uuid, maximum: maximum)
        if let idx = StationCatalogOps.indexByUUID(window, uuid: station.uuid) {
            return PlaybackQueue(stations: window, currentIndex: idx)
        }
        if station.isPlayableURL {
            return PlaybackQueue(stations: [station], currentIndex: 0)
        }
        return PlaybackQueue()
    }

    public mutating func stepNext() -> Station? {
        guard !stations.isEmpty else { return nil }
        let nextIndex = ((currentIndex ?? -1) + 1) % stations.count
        currentIndex = nextIndex
        return stations[nextIndex]
    }

    public mutating func stepPrevious() -> Station? {
        guard !stations.isEmpty else { return nil }
        let prevIndex = ((currentIndex ?? 0) - 1 + stations.count) % stations.count
        currentIndex = prevIndex
        return stations[prevIndex]
    }

    public mutating func replaceStation(_ updated: Station) {
        for idx in stations.indices where stations[idx].uuid == updated.uuid {
            stations[idx] = updated
        }
    }
}

public enum AudioRouteKind: String, Codable, Equatable, Sendable {
    case local
    case airPlay
    case bluetooth
    case usb
    case hdmi
    case unknown
}

public struct AudioRouteInfo: Identifiable, Equatable, Hashable, Sendable {
    public let id: String // Empty string represents "System default"
    public let name: String
    public let kind: AudioRouteKind
    public let isDefault: Bool

    public init(id: String, name: String, kind: AudioRouteKind, isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isDefault = isDefault
    }

    public static let systemDefault = AudioRouteInfo(
        id: "",
        name: "System default",
        kind: .local,
        isDefault: true
    )

    public var isRemoteAirPlay: Bool {
        kind == .airPlay
    }
}

public struct ActiveRouteSummary: Equatable, Sendable {
    public let destinationName: String
    public let isRemoteAirPlay: Bool
    public let isMultiRouteAvailable: Bool
    public let selectedOutputUID: String

    public init(
        destinationName: String = "Mac Speakers",
        isRemoteAirPlay: Bool = false,
        isMultiRouteAvailable: Bool = false,
        selectedOutputUID: String = ""
    ) {
        self.destinationName = destinationName
        self.isRemoteAirPlay = isRemoteAirPlay
        self.isMultiRouteAvailable = isMultiRouteAvailable
        self.selectedOutputUID = selectedOutputUID
    }
}
