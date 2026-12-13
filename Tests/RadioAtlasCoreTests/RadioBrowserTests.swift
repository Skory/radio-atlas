import Foundation
import Testing
@testable import RadioAtlasCore

@Suite("Radio Browser parsing, search, and client")
struct RadioBrowserTests {
    @Test func normalizationSanitizesDeduplicatesAndValidates() throws {
        let json = """
        [
          {
            "stationuuid": "11111111-1111-1111-1111-111111111111",
            "name": "  Classic\\tVinyl\\nHD  ",
            "url": "http://fallback.example/stream",
            "url_resolved": "https://resolved.example/stream.mp3",
            "country": "United States",
            "countrycode": "us",
            "tags": "classical,  jazz, classical, ambient",
            "codec": "MP3",
            "bitrate": 320,
            "votes": 42,
            "clickcount": 1000,
            "geo_lat": 40.71,
            "geo_long": -74.0
          },
          {
            "stationuuid": "11111111-1111-1111-1111-111111111111",
            "name": "Duplicate should be skipped",
            "url": "https://dup.example/stream"
          },
          {
            "stationuuid": "22222222-2222-2222-2222-222222222222",
            "name": "Bad scheme",
            "url": "file:///etc/passwd"
          },
          {
            "stationuuid": "33333333-3333-3333-3333-333333333333",
            "name": "Bad coordinates",
            "url": "https://valid.example/stream",
            "geo_lat": 999,
            "geo_long": 10
          },
          {
            "stationuuid": "44444444-4444-4444-4444-444444444444",
            "name": "Fallback URL station",
            "url": "http://original.example/live",
            "url_resolved": "",
            "countrycode": "gb"
          }
        ]
        """.data(using: .utf8)!

        let stations = try RadioBrowserNormalizer.decodeAndNormalize(json)
        #expect(stations.count == 2)
        #expect(stations[0].name == "Classic Vinyl HD")
        #expect(stations[0].url == "https://resolved.example/stream.mp3")
        #expect(stations[0].countryCode == "US")
        #expect(stations[0].detailsLine(tagLimit: 2) == "US · MP3 · 320 kbps · classical · jazz")

        #expect(stations[1].uuid == "44444444-4444-4444-4444-444444444444")
        #expect(stations[1].url == "http://original.example/live")
        #expect(stations[1].countryCode == "GB")
        #expect(stations[1].coordinate == nil)
    }

    @Test func trackMetadataParsingMatchesOriginalRules() {
        let standard = TrackMetadata.parse(rawTitle: "Daft Punk - Around The World", stationName: "FIP")
        #expect(standard.artist == "Daft Punk")
        #expect(standard.title == "Around The World")
        #expect(standard.displayLine == "Around The World · Daft Punk")
        #expect(standard.copyText == "Daft Punk - Around The World")

        let prefixed = TrackMetadata.parse(rawTitle: "FIP - Miles Davis – So What", stationName: "FIP")
        #expect(prefixed.artist == "Miles Davis")
        #expect(prefixed.title == "So What")

        let partialPrefix = TrackMetadata.parse(rawTitle: "Rockwell - Somebody's Watching Me", stationName: "Rock")
        #expect(partialPrefix.artist == "Rockwell")
        #expect(partialPrefix.title == "Somebody's Watching Me")

        let sameAsStation = TrackMetadata.parse(rawTitle: "Classic Vinyl HD", stationName: "Classic Vinyl HD")
        #expect(sameAsStation.isEmpty)
    }

    @Test func clientMirrorFailoverAndRandomExclusions() async throws {
        let mock = MockTransport()
        let payload = """
        [
          {"stationuuid":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","name":"Old","url":"https://old.example/1","countrycode":"US"},
          {"stationuuid":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","name":"Fresh","url":"https://fresh.example/2","countrycode":"JP"}
        ]
        """.data(using: .utf8)!
        await mock.enqueueFailure()
        await mock.enqueueSuccess(payload)

        let client = RadioBrowserClient(
            transport: mock,
            mirrors: ["https://mirror1.api.radio-browser.info", "https://mirror2.api.radio-browser.info"],
            retriesPerMirror: 1
        )
        let random = try await client.fetchRandom(excluding: ["aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"])
        #expect(random.map(\.uuid) == ["bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"])
    }

    @Test func searchUsesCountryAliasesAndTags() throws {
        let atlas = try CountryAtlas.loadBundled()
        let usStation = Station(uuid: "1", name: "Jazz FM", url: "https://a.example", country: "United States", countryCode: "US", tags: "jazz")
        let gbStation = Station(uuid: "2", name: "BBC 6", url: "https://b.example", country: "United Kingdom", countryCode: "GB", tags: "indie")

        let usMatches = StationCatalogOps.searchStations([usStation, gbStation], query: "USA", countryNames: atlas.searchLookup)
        #expect(usMatches.map(\.uuid) == ["1"])

        let ukMatches = StationCatalogOps.searchStations([usStation, gbStation], query: "UK", countryNames: atlas.searchLookup)
        #expect(ukMatches.map(\.uuid) == ["2"])

        let tagMatches = StationCatalogOps.searchStations([usStation, gbStation], query: "indie", countryNames: atlas.searchLookup)
        #expect(tagMatches.map(\.uuid) == ["2"])
    }
}

private actor MockTransport: HTTPDataTransport {
    private var responses: [Result<Data, Error>] = []

    func enqueueFailure() {
        responses.append(.failure(URLError(.cannotConnectToHost)))
    }

    func enqueueSuccess(_ data: Data) {
        responses.append(.success(data))
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let next = responses.isEmpty ? .failure(URLError(.badServerResponse)) : responses.removeFirst()
        switch next {
        case .success(let data):
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (data, response)
        case .failure(let error):
            throw error
        }
    }
}
