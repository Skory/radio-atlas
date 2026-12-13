import Foundation
import Testing
@testable import RadioAtlasCore

@Suite("Stream resolution, URL validation, and favicon security")
struct StreamResolverAndValidatorTests {
    @Test func destinationValidatorRejectsUnsafeURLsAndPrivateIPs() {
        #expect(throws: (any Error).self) {
            try DestinationValidator.validateURLSyntax("file:///etc/passwd")
        }
        #expect(throws: (any Error).self) {
            try DestinationValidator.validateURLSyntax("https://user:pass@example.com/stream")
        }
        #expect(throws: (any Error).self) {
            try DestinationValidator.validateURLSyntax("http://localhost:8000/live")
        }
        let ok = try? DestinationValidator.validateURLSyntax("https://stream.example.org/radio.mp3")
        #expect(ok != nil)

        #expect(DestinationValidator.isPublicIPLiteral("127.0.0.1") == false)
        #expect(DestinationValidator.isPublicIPLiteral("10.0.0.5") == false)
        #expect(DestinationValidator.isPublicIPLiteral("192.168.1.10") == false)
        #expect(DestinationValidator.isPublicIPLiteral("172.16.4.1") == false)
        #expect(DestinationValidator.isPublicIPLiteral("169.254.1.1") == false)
        #expect(DestinationValidator.isPublicIPLiteral("198.18.0.5", allowFakeIP: false) == false)
        #expect(DestinationValidator.isPublicIPLiteral("198.18.0.5", allowFakeIP: true) == true)
        #expect(DestinationValidator.isPublicIPLiteral("1.1.1.1") == true)
        #expect(DestinationValidator.isPublicIPLiteral("::1") == false)
        #expect(DestinationValidator.isPublicIPLiteral("fe80::1") == false)
        #expect(DestinationValidator.isPublicIPLiteral("::ffff:127.0.0.1") == false)
        #expect(DestinationValidator.isPublicIPLiteral("2606:4700:4700::1111") == true)
    }

    @Test func plsAndM3uPlaylistParsingExtractsFirstEntry() {
        let base = URL(string: "https://radio.example/listen.pls")!
        let pls = """
        [playlist]
        NumberOfEntries=2
        File1=https://stream1.example:8000/live.mp3
        Title1=Primary
        File2=https://stream2.example:8000/backup.mp3
        """
        let extractedPLS = StreamURLResolver.parseFirstStreamURL(fromPlaylistText: pls, baseURL: base)
        #expect(extractedPLS?.absoluteString == "https://stream1.example:8000/live.mp3")

        let m3u = """
        #EXTM3U
        #EXTINF:-1,Example Radio
        https://audio.example/stream.aac
        """
        let extractedM3U = StreamURLResolver.parseFirstStreamURL(fromPlaylistText: m3u, baseURL: base)
        #expect(extractedM3U?.absoluteString == "https://audio.example/stream.aac")

        let empty = "#EXTM3U\n# nothing here\n"
        #expect(StreamURLResolver.parseFirstStreamURL(fromPlaylistText: empty, baseURL: base) == nil)

        let hls = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-STREAM-INF:BANDWIDTH=128000\nchunklist.m3u8"
        #expect(StreamURLResolver.isHLSContent(hls))
    }

    @Test func faviconRasterValidationAcceptsBoundedPNGOnly() {
        #expect(!StationCache.isValidRasterArtwork(Data("not an image".utf8)))
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg=="
        let validPNG = Data(base64Encoded: pngBase64)!
        #expect(StationCache.isValidRasterArtwork(validPNG))
    }
}
