import Foundation

public enum StreamResolutionError: Error, LocalizedError, Equatable, Sendable {
    case emptyPlaylist
    case invalidStreamURL(String)

    public var errorDescription: String? {
        switch self {
        case .emptyPlaylist:
            return "Station playlist is empty"
        case .invalidStreamURL(let reason):
            return reason
        }
    }
}

/// Resolves .pls and non-HLS .m3u radio playlists into the first playable stream URL,
/// keeping HLS (.m3u8) and direct audio streams untouched for AVPlayer.
public enum StreamURLResolver {
    private static let maxPlaylistBytes = 262_144

    public static func isPlaylistExtension(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "pls" || ext == "m3u" || ext == "xspf"
    }

    public static func isHLSContent(_ text: String) -> Bool {
        let upper = text.uppercased()
        return upper.contains("#EXT-X-STREAM-INF")
            || upper.contains("#EXT-X-TARGETDURATION")
            || upper.contains("#EXT-X-VERSION")
            || upper.contains("#EXT-X-MEDIA-SEQUENCE")
    }

    public static func parseFirstStreamURL(fromPlaylistText text: String, baseURL: URL) -> URL? {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        // 1. PLS format: File1=http://...
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("file"),
               let eqIndex = trimmed.firstIndex(of: "=") {
                let lhs = trimmed[..<eqIndex].trimmingCharacters(in: .whitespaces)
                if lhs.lowercased().dropFirst(4).allSatisfy(\.isNumber), lhs.count > 4 {
                    let candidate = String(trimmed[trimmed.index(after: eqIndex)...])
                        .trimmingCharacters(in: .whitespaces)
                    if let url = validatedCandidate(candidate, baseURL: baseURL) {
                        return url
                    }
                }
            }
        }

        // 2. XSPF format: <location>http://...</location>
        if let range = text.range(of: #"<location>\s*([^<\s]+)\s*</location>"#, options: [.regularExpression, .caseInsensitive]) {
            let match = String(text[range])
            let stripped = match
                .replacingOccurrences(of: #"</?location>"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = validatedCandidate(stripped, baseURL: baseURL) {
                return url
            }
        }

        // 3. Plain M3U format: first non-comment URL line
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if let url = validatedCandidate(trimmed, baseURL: baseURL) {
                return url
            }
        }

        return nil
    }

    private static func validatedCandidate(_ candidate: String, baseURL: URL) -> URL? {
        guard !candidate.isEmpty else { return nil }
        if let resolved = URL(string: candidate, relativeTo: baseURL)?.absoluteURL {
            return try? DestinationValidator.validateURLSyntax(resolved.absoluteString)
        }
        return nil
    }

    public static func resolvePlayableURL(
        _ rawURL: String,
        allowFakeIP: Bool = false,
        transport: HTTPDataTransport = URLSessionTransport()
    ) async throws -> URL {
        let initialURL = try await DestinationValidator.validatePublicDestination(rawURL, allowFakeIP: allowFakeIP)

        // HLS playlists go directly to AVPlayer.
        if initialURL.pathExtension.lowercased() == "m3u8" {
            return initialURL
        }

        guard isPlaylistExtension(initialURL) else {
            return initialURL
        }

        var request = URLRequest(url: initialURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(RadioBrowserClient.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport.data(for: request)
        } catch {
            // If playlist fetch fails, let AVPlayer try directly as fallback unless canceled.
            if error is CancellationError { throw error }
            return initialURL
        }

        let finalURL = response.url ?? initialURL
        let mime = (response.mimeType ?? "").lowercased()
        let looksLikeAudioStream = mime.hasPrefix("audio/") && !mime.contains("mpegurl") && !mime.contains("scpls")
        if looksLikeAudioStream || data.count > maxPlaylistBytes {
            return finalURL
        }

        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return finalURL
        }

        if isHLSContent(text) {
            return finalURL
        }

        guard let extracted = parseFirstStreamURL(fromPlaylistText: text, baseURL: finalURL) else {
            throw StreamResolutionError.emptyPlaylist
        }
        return try await DestinationValidator.validatePublicDestination(extracted.absoluteString, allowFakeIP: allowFakeIP)
    }
}
