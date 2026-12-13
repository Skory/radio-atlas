import Foundation
import Testing
@testable import RadioAtlasCore

@Suite("Persistence, playback queue, and audio routing")
struct StateAndQueueTests {
    @Test func stateStorePersistsAndProtectsCorruptedFile() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RadioAtlasStateTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("state.json")

        let store = StateStore(fileURL: fileURL)
        let initial = try await store.load()
        #expect(initial.volume == 70)
        #expect(initial.favorites.isEmpty)
        #expect(initial.recent.isEmpty)

        let s1 = Station(uuid: "11111111-1111-1111-1111-111111111111", name: "Station One", url: "https://one.example/live")
        let s2 = Station(uuid: "22222222-2222-2222-2222-222222222222", name: "Station Two", url: "https://two.example/live")

        let afterFav = try await store.toggleFavorite(s1)
        #expect(afterFav.favorites.map(\.uuid) == [s1.uuid])

        let afterRecent = try await store.recordPlayed(s2)
        #expect(afterRecent.recent.map(\.uuid) == [s2.uuid])
        #expect(afterRecent.lastStationUUID == s2.uuid)

        _ = try await store.setVolume(42)
        _ = try await store.setMuted(true)
        _ = try await store.setOutput("BuiltInSpeakerDevice")

        let reloaded = try await StateStore(fileURL: fileURL).load()
        #expect(reloaded.favorites.map(\.uuid) == [s1.uuid])
        #expect(reloaded.recent.map(\.uuid) == [s2.uuid])
        #expect(reloaded.volume == 42)
        #expect(reloaded.isMuted)
        #expect(reloaded.output == "BuiltInSpeakerDevice")

        try Data("{not valid json".utf8).write(to: fileURL)
        let corruptedStore = StateStore(fileURL: fileURL)
        await #expect(throws: StateStoreError.self) {
            _ = try await corruptedStore.load()
        }
        let rawAfter = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(rawAfter == "{not valid json")
    }

    @Test func playbackQueueCircularNavigationAndWindow() {
        let stations = (0..<10).map { i in
            Station(uuid: "00000000-0000-0000-0000-00000000000\(i)", name: "S\(i)", url: "https://s\(i).example/stream")
        }
        var queue = PlaybackQueue.windowed(from: stations, startingAt: stations[0], maximum: 5)
        #expect(queue.count == 5)
        #expect(queue.currentStation?.uuid == stations[0].uuid)

        let next = queue.stepNext()
        #expect(next?.uuid == stations[1].uuid)

        let prev = queue.stepPrevious()
        #expect(prev?.uuid == stations[0].uuid)
    }

    @Test func playbackStateMachineTransitions() {
        let s = Station(uuid: "11111111-1111-1111-1111-111111111111", name: "Test", url: "https://test.example/live")
        #expect(!PlaybackState.idle.isActiveSession)
        #expect(PlaybackState.loading(s).isActiveSession)
        #expect(PlaybackState.playing(s).isPlaying)
        #expect(PlaybackState.paused(s).isPaused)
        #expect(!PlaybackState.stopped(s).isActiveSession)
        #expect(PlaybackState.failed(s, message: "Stream disconnected", detail: "timeout").errorMessage == "Stream disconnected")
    }

    @Test @MainActor func audioRoutingManagerEnumeratesCoreAudioAndTracksAirPlay() {
        let manager = AudioRoutingManager()
        #expect(manager.outputChoices.first == AudioRouteInfo.systemDefault)
        #expect(!manager.activeSummary.isRemoteAirPlay)

        manager.updateExternalPlaybackActive(true)
        #expect(manager.activeSummary.isRemoteAirPlay)

        manager.updateExternalPlaybackActive(false)
        #expect(!manager.activeSummary.isRemoteAirPlay)
    }

    @Test func automationCommandParsesRadioAtlasURLs() {
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://play?uuid=11111111-1111-1111-1111-111111111111")!) == .play(uuid: "11111111-1111-1111-1111-111111111111"))
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://toggle")!) == .toggle)
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://stop")!) == .stop)
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://next")!) == .next)
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://previous")!) == .previous)
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://random")!) == .random)
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://mute")!) == .mute)
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://open")!) == .open)
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://search?q=jazz")!) == .search(query: "jazz"))
        #expect(AutomationCommand.parse(url: URL(string: "https://example.com/toggle")!) == nil)
        #expect(AutomationCommand.parse(url: URL(string: "radioatlas://play?uuid=")!) == nil)
    }

    @Test func nowPlayingSnapshotRoundTripsOnDisk() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RadioAtlasSnapshotTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let file = tempDir.appendingPathComponent("now-playing.json")

        let station = Station(uuid: "11111111-1111-1111-1111-111111111111", name: "FIP", url: "https://fip.example/live", country: "France", countryCode: "FR")
        let snapshot = NowPlayingSnapshot(
            playbackState: .playing(station),
            track: TrackMetadata(artist: "Daft Punk", title: "Around The World"),
            volume: 80,
            isMuted: false,
            route: ActiveRouteSummary(destinationName: "Living Room HomePod", isRemoteAirPlay: true)
        )
        snapshot.writeAtomically(to: file)

        let data = try Data(contentsOf: file)
        let decoded = try JSONDecoder().decode(NowPlayingSnapshot.self, from: data)
        #expect(decoded.status == "playing")
        #expect(decoded.station?.uuid == station.uuid)
        #expect(decoded.trackArtist == "Daft Punk")
        #expect(decoded.trackTitle == "Around The World")
        #expect(decoded.isAirPlay)
    }
}
