import Foundation

public struct TrackMetadata: Equatable, Sendable {
    public let artist: String
    public let title: String

    public init(artist: String = "", title: String = "") {
        self.artist = artist
        self.title = title
    }

    public var isEmpty: Bool {
        title.isEmpty && artist.isEmpty
    }

    public var displayLine: String {
        if !artist.isEmpty && !title.isEmpty {
            return "\(title) · \(artist)"
        }
        return title.isEmpty ? artist : title
    }

    public var copyText: String {
        if !artist.isEmpty && !title.isEmpty {
            return "\(artist) - \(title)"
        }
        return title.isEmpty ? artist : title
    }

    /// Faithfully mirrors RadioModel.trackParts(rawTitle, stationName).
    public static func parse(rawTitle: String?, stationName: String?) -> TrackMetadata {
        let cleanedRaw = TextSanitizer.clean(rawTitle)
        let station = TextSanitizer.clean(stationName)
        guard !cleanedRaw.isEmpty else { return TrackMetadata() }
        if !station.isEmpty && cleanedRaw.lowercased() == station.lowercased() {
            return TrackMetadata()
        }

        let leadingJunk = CharacterSet(charactersIn: " \t:|-–—·")
        var title = trimLeading(cleanedRaw, in: leadingJunk)

        if !station.isEmpty && title.lowercased().hasPrefix(station.lowercased()) {
            let rest = String(title.dropFirst(station.count))
            if rest.isEmpty {
                title = ""
            } else if matchesStationSeparator(rest) {
                let sepChars = CharacterSet(charactersIn: " \t:|-–—·/")
                title = trimLeading(rest, in: sepChars)
            }
        }

        guard !title.isEmpty else { return TrackMetadata() }

        if let range = title.range(of: #"\s+[-–—]\s+"#, options: .regularExpression) {
            let left = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(title[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !left.isEmpty && !right.isEmpty {
                return TrackMetadata(artist: left, title: right)
            }
        }
        return TrackMetadata(artist: "", title: title)
    }

    private static func trimLeading(_ value: String, in set: CharacterSet) -> String {
        var idx = value.startIndex
        while idx < value.endIndex {
            let ch = value[idx]
            let allInSet = ch.unicodeScalars.allSatisfy { set.contains($0) }
            if !allInSet { break }
            idx = value.index(after: idx)
        }
        return String(value[idx...]).trimmingCharacters(in: .whitespaces)
    }

    private static func matchesStationSeparator(_ rest: String) -> Bool {
        rest.range(of: #"^(\s+[-–—|·:/]\s+|\s*[:|·]\s*)"#, options: .regularExpression) != nil
    }
}
