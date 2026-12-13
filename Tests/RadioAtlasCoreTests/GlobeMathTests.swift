import Testing
@testable import RadioAtlasCore

@Suite("Globe math and country geometry")
struct GlobeMathTests {
    @Test func wrapLongitudeNormalizesAngles() {
        #expect(abs(GlobeMath.wrapLongitude(0) - 0) < 1e-9)
        #expect(abs(GlobeMath.wrapLongitude(190) - (-170)) < 1e-9)
        #expect(abs(GlobeMath.wrapLongitude(-190) - 170) < 1e-9)
        #expect(abs(GlobeMath.wrapLongitude(540) - (-180)) < 1e-9)
    }

    @Test func projectAndUnprojectRoundTrip() throws {
        let centreLat = 28.0
        let centreLon = -45.0
        let targetLat = 40.7128
        let targetLon = -74.0060

        let projected = GlobeMath.project(
            latitude: targetLat,
            longitude: targetLon,
            centreLatitude: centreLat,
            centreLongitude: centreLon
        )
        #expect(projected.z > 0)

        let unprojected = try #require(
            GlobeMath.unproject(
                normalizedX: projected.x,
                normalizedY: projected.y,
                centreLatitude: centreLat,
                centreLongitude: centreLon
            )
        )
        #expect(abs(unprojected.latitude - targetLat) < 1e-6)
        #expect(abs(unprojected.longitude - targetLon) < 1e-6)
    }

    @Test func unprojectOutsideUnitCircleReturnsNil() {
        #expect(GlobeMath.unproject(normalizedX: 0.9, normalizedY: 0.9, centreLatitude: 0, centreLongitude: 0) == nil)
    }

    @Test func bundledCountryAtlasLoadsHitTestsAndEstimatesLocations() throws {
        let atlas = try CountryAtlas.loadBundled()
        #expect(atlas.features.count >= 170)
        #expect(atlas.resolveCountryCode(for: "USA") == "US")
        #expect(atlas.resolveCountryCode(for: "uk") == "GB")
        #expect(atlas.resolveCountryCode(for: "japan") == "JP")

        let us = try #require(GlobeMath.countryAt(features: atlas.features, latitude: 39.0, longitude: -98.0))
        #expect(us.code == "US")

        let fr = try #require(GlobeMath.countryAt(features: atlas.features, latitude: 46.6, longitude: 2.2))
        #expect(fr.code == "FR")

        let est1 = try #require(GlobeMath.estimatedCountryLocation(features: atlas.features, code: "US", key: "station-abc"))
        let est2 = try #require(GlobeMath.estimatedCountryLocation(features: atlas.features, code: "US", key: "station-abc"))
        #expect(est1 == est2)
        let hit = GlobeMath.countryAt(features: atlas.features, latitude: est1.latitude, longitude: est1.longitude)
        #expect(hit?.code == "US")
    }

    @Test func kineticPhysicsDeceleratesAndClampsPoles() {
        let launch = GlobeMath.kineticLaunchVelocity(x: 600, y: 0, minimumSpeed: 120, maximumSpeed: 2400)
        #expect(launch.active)

        let tooSlow = GlobeMath.kineticLaunchVelocity(x: 50, y: 50, minimumSpeed: 120, maximumSpeed: 2400)
        #expect(!tooSlow.active)

        var state = KineticRotationState(longitude: 0, latitude: 76, velocityX: 500, velocityY: 800, active: true)
        let config = KineticConfig(deceleration: 1800, scale: 1.0)
        for _ in 0..<120 {
            state = GlobeMath.advanceKineticRotation(state, elapsedSeconds: 1.0 / 60.0, config: config)
            #expect(state.latitude <= 78.0)
            #expect(state.latitude >= -78.0)
            if !state.active { break }
        }
        #expect(!state.active)
    }

    @Test func nearestVisibleStationPrefersNonExcluded() {
        let s1 = Station(uuid: "a", name: "Center", url: "https://a.example", latitude: 20, longitude: -20)
        let s2 = Station(uuid: "b", name: "Nearby", url: "https://b.example", latitude: 22, longitude: -18)
        let picked = GlobeMath.nearestVisibleStation(
            in: [s1, s2],
            centreLatitude: 20,
            centreLongitude: -20,
            excludedUUID: "a",
            width: 800,
            height: 600,
            scale: 1.0
        )
        #expect(picked?.uuid == "b")
    }
}
