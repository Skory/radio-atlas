import Foundation

public enum AutomationCommand: Equatable, Sendable {
    case play(uuid: String)
    case toggle
    case stop
    case next
    case previous
    case random
    case mute
    case open
    case search(query: String)

    public static let urlScheme = "radioatlas"

    public static func parse(url: URL) -> AutomationCommand? {
        guard url.scheme?.lowercased() == urlScheme else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = (components?.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let queryItems = components?.queryItems ?? []

        func queryValue(_ name: String) -> String {
            queryItems.first(where: { $0.name.lowercased() == name })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }

        switch host {
        case "play":
            let uuid = queryValue("uuid")
            guard !uuid.isEmpty,
                  uuid.range(of: #"^[0-9A-Za-z_-]{1,64}$"#, options: .regularExpression) != nil else {
                return nil
            }
            return .play(uuid: uuid)
        case "toggle", "playpause", "play-pause":
            return .toggle
        case "stop":
            return .stop
        case "next":
            return .next
        case "previous", "prev":
            return .previous
        case "random", "shuffle":
            return .random
        case "mute":
            return .mute
        case "open", "show", "":
            return .open
        case "search":
            let q = String(queryValue("q").prefix(128))
            return q.isEmpty ? .open : .search(query: q)
        default:
            return nil
        }
    }
}

public struct NowPlayingSnapshot: Codable, Equatable, Sendable {
    public let status: String
    public let station: Station?
    public let trackTitle: String
    public let trackArtist: String
    public let volume: Int
    public let isMuted: Bool
    public let outputName: String
    public let isAirPlay: Bool
    public let updatedAt: Double

    public init(
        playbackState: PlaybackState,
        track: TrackMetadata,
        volume: Int,
        isMuted: Bool,
        route: ActiveRouteSummary,
        updatedAt: Date = Date()
    ) {
        switch playbackState {
        case .idle: self.status = "idle"
        case .loading: self.status = "loading"
        case .playing: self.status = "playing"
        case .paused: self.status = "paused"
        case .stopped: self.status = "stopped"
        case .failed: self.status = "failed"
        }
        self.station = playbackState.station
        self.trackTitle = track.title
        self.trackArtist = track.artist
        self.volume = volume
        self.isMuted = isMuted
        self.outputName = route.destinationName
        self.isAirPlay = route.isRemoteAirPlay
        self.updatedAt = updatedAt.timeIntervalSince1970
    }

    public static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return appSupport
            .appendingPathComponent("RadioAtlas", isDirectory: true)
            .appendingPathComponent("now-playing.json")
    }

    public func writeAtomically(to url: URL = NowPlayingSnapshot.defaultFileURL()) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(self)
            try data.write(to: url, options: .atomic)
        } catch {
            // Best-effort status snapshot for external integrations such as Raycast.
        }
    }
}
