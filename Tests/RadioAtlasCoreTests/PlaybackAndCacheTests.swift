import Foundation
import Testing
@testable import RadioAtlasCore

@Suite("Cache, playback controller, and station operations")
struct PlaybackAndCacheTests {
    @Test func stationCachePersistsWorldAndCountryWithTTL() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RadioAtlasCacheTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = StationCache(rootDirectory: tempDir, ttl: 3600)
        let worldStation = Station(
            uuid: "11111111-1111-1111-1111-111111111111",
            name: "World FM",
            url: "https://world.example/live",
            country: "France",
            countryCode: "FR",
            latitude: 48.85,
            longitude: 2.35
        )
        await cache.saveWorld([worldStation])
        let loadedWorld = try #require(await cache.loadWorld())
        #expect(loadedWorld.isFresh)
        #expect(loadedWorld.stations.map(\.uuid) == [worldStation.uuid])

        await cache.saveCountry(code: "FR", stations: [worldStation])
        let loadedFR = try #require(await cache.loadCountry(code: "FR"))
        #expect(loadedFR.isFresh)
        #expect(loadedFR.stations.count == 1)

        await cache.clearAll()
        #expect(await cache.loadWorld() == nil)
        #expect(await cache.loadCountry(code: "FR") == nil)
    }

    @Test func mergeGeoStationsEstimatesMissingCoordinatesAndPrioritizesCountry() throws {
        let atlas = try CountryAtlas.loadBundled()
        let withGeo = Station(uuid: "1", name: "Geo", url: "https://a.example", countryCode: "US", latitude: 40.7, longitude: -74.0)
        let missingGeo = Station(uuid: "2", name: "NoGeo", url: "https://b.example", countryCode: "DE")

        let merged = StationCatalogOps.mergeGeoStations(
            primary: [withGeo],
            secondary: [missingGeo],
            countries: atlas.features
        )
        #expect(merged.count == 2)
        #expect(merged[0].estimatedLocation == false)
        #expect(merged[1].estimatedLocation == true)
        #expect(merged[1].coordinate != nil)

        let prioritized = StationCatalogOps.prioritizeStations([missingGeo], [withGeo, missingGeo], maximum: 10)
        #expect(prioritized.map(\.uuid) == ["2", "1"])
    }

    @Test func stationHitTestingFindsNearestWithinRadius() {
        let nyc = Station(uuid: "nyc", name: "NYC", url: "https://nyc.example", latitude: 40.71, longitude: -74.0)
        let pos = GlobeMath.stationPosition(nyc, width: 800, height: 600, scale: 1.0, centreLatitude: 40.71, centreLongitude: -74.0)
        #expect(pos != nil)
        if let pos {
            let hit = GlobeMath.stationAt(
                in: [nyc],
                x: pos.x + 5,
                y: pos.y - 5,
                width: 800,
                height: 600,
                scale: 1.0,
                centreLatitude: 40.71,
                centreLongitude: -74.0,
                hitRadius: 12
            )
            #expect(hit?.uuid == "nyc")

            let miss = GlobeMath.stationAt(
                in: [nyc],
                x: pos.x + 30,
                y: pos.y + 30,
                width: 800,
                height: 600,
                scale: 1.0,
                centreLatitude: 40.71,
                centreLongitude: -74.0,
                hitRadius: 12
            )
            #expect(miss == nil)
        }
    }

    @Test @MainActor func playbackControllerVolumeMuteAndStopTransitions() {
        let controller = AudioPlaybackController()
        controller.setVolume(85)
        #expect(controller.volume == 85)
        #expect(abs(controller.player.volume - 0.85) < 0.01)

        controller.changeVolume(by: 50)
        #expect(controller.volume == 100)

        controller.toggleMute()
        #expect(controller.isMuted)
        #expect(controller.player.isMuted)

        controller.toggleMute()
        #expect(!controller.isMuted)

        let station = Station(uuid: "11111111-1111-1111-1111-111111111111", name: "Bad Local", url: "http://127.0.0.1:8000/stream")
        controller.play(station: station, inCatalog: [station])
        #expect(controller.state.isLoading)
        #expect(controller.queue.count == 1)

        controller.stop()
        #expect(controller.state.isStopped)
    }

    @Test @MainActor func playbackControllerRejectsPrivateIPDestination() async throws {
        let controller = AudioPlaybackController()
        let station = Station(uuid: "11111111-1111-1111-1111-111111111111", name: "Private LAN", url: "http://192.168.1.50:8000/live")
        controller.play(station: station, inCatalog: [station], allowFakeIP: false)
        try await Task.sleep(for: .milliseconds(150))
        #expect(controller.state.errorMessage != nil)
        #expect(controller.state.station?.uuid == station.uuid)
    }
}
