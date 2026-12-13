import Foundation
import AppKit
import SwiftUI
import UserNotifications
import RadioAtlasCore

public enum BrowseMode: Equatable {
    case world
    case country(code: String, name: String)
    case search(query: String)
    case random
    case favorites
    case recent

    public var isRemote: Bool {
        switch self {
        case .favorites, .recent: return false
        default: return true
        }
    }

    public var activeTab: SidebarTab {
        switch self {
        case .favorites: return .favorites
        case .recent: return .recent
        default: return .world
        }
    }
}

public enum SidebarTab: String, CaseIterable, Identifiable {
    case world = "World"
    case favorites = "Favorites"
    case recent = "Recent"

    public var id: String { rawValue }
}

@MainActor
@Observable
public final class AppStore {
    public static let worldStationLimit = 5000

    // Services
    public let client: RadioBrowserClient
    public let cache: StationCache
    public let stateStore: StateStore
    public let playback: AudioPlaybackController
    public let routing: AudioRoutingManager

    // Atlas data
    public private(set) var atlas: CountryAtlas
    public var worldStations: [Station] = [] { didSet { rebuildGeoStations() } }
    public var results: [Station] = [] { didSet { rebuildGeoStations() } }
    public var favorites: [Station] = [] { didSet { if mode == .favorites { rebuildGeoStations() } } }
    public var recent: [Station] = [] { didSet { if mode == .recent { rebuildGeoStations() } } }
    public private(set) var currentGeoStations: [Station] = []

    // Browsing & selection state
    public var mode: BrowseMode = .world { didSet { if mode != oldValue { rebuildGeoStations() } } }
    public var searchText: String = ""
    public var selectedStationID: String?
    public var keyboardSelectionVisible: Bool = false
    public var activeCountryCode: String = ""
    public var activeCountryName: String = ""
    public var helpVisible: Bool = false
    public var outputMenuOpen: Bool = false
    public var globeCommand: GlobeCommand?
    public var globeStatus: GlobeViewportStatus = GlobeViewportStatus()

    // Playback & routing mirrored for SwiftUI observation
    public private(set) var playbackState: PlaybackState = .idle
    public private(set) var queueCount: Int = 0
    public private(set) var trackMetadata: TrackMetadata = TrackMetadata()
    public private(set) var volume: Int = PersistedState.defaultVolume
    public private(set) var isMuted: Bool = false
    public private(set) var playingArtwork: NSImage?
    public private(set) var routeSummary: ActiveRouteSummary = ActiveRouteSummary()
    public private(set) var outputChoices: [AudioRouteInfo] = [.systemDefault]

    // Status & feedback
    public var isFetching: Bool = false
    public var fetchError: String = ""
    public var localError: String = ""
    public var trackCopied: Bool = false

    // Preferences
    public var appearance: AppAppearance = .dark
    public var showMenuBarPlayer: Bool = true
    public var enableNotifications: Bool = false
    public var enableGlobalHotkeys: Bool = true
    public var allowFakeIP: Bool = false

    public let hotkeys = GlobalHotkeyManager()
    public var onRequestToggleMainWindow: (() -> Void)?
    public var onRequestShowMainWindow: (() -> Void)?

    // Internal task management
    private var fetchTask: Task<Void, Never>?
    private var searchDebounceTask: Task<Void, Never>?
    private var worldExpandTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var trackCopiedTask: Task<Void, Never>?
    private var volumePersistTask: Task<Void, Never>?
    private var worldExpansionMisses = 0
    private var lastRandomUUID = ""
    private var isBootstrapped = false

    public init() {
        self.client = RadioBrowserClient()
        self.cache = StationCache()
        self.stateStore = StateStore()
        self.routing = AudioRoutingManager()
        self.playback = AudioPlaybackController(routingManager: routing)
        self.atlas = (try? CountryAtlas.loadBundled()) ?? CountryAtlas(features: [], searchLookup: [:])
        if atlas.features.isEmpty {
            self.fetchError = "Map data could not be loaded"
        }

        wirePlaybackCallbacks()
        wireHotkeys()
        syncRoutingState()
        writeNowPlayingSnapshot()
    }

    // MARK: - Derived Properties

    public var displayStations: [Station] {
        switch mode {
        case .favorites: return favorites
        case .recent: return recent
        default: return results
        }
    }

    private func rebuildGeoStations() {
        currentGeoStations = StationCatalogOps.mergeGeoStations(
            primary: worldStations,
            secondary: displayStations,
            countries: atlas.features,
            maximum: 5500
        )
    }

    public var selectedStation: Station? {
        guard let selectedStationID else { return displayStations.first }
        return displayStations.first(where: { $0.uuid == selectedStationID }) ?? displayStations.first
    }

    public var playingStation: Station? {
        playbackState.isActiveSession ? playbackState.station : nil
    }

    public var playingStationUUID: String {
        playingStation?.uuid ?? ""
    }

    public var globeSelectedStation: Station? {
        playingStation ?? selectedStation
    }

    public var favoriteUUIDs: Set<String> {
        Set(favorites.map(\.uuid))
    }

    public func isFavorite(_ uuid: String) -> Bool {
        !uuid.isEmpty && favorites.contains(where: { $0.uuid == uuid })
    }

    public var preferredColorScheme: ColorScheme? {
        switch appearance {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    // MARK: - Lifecycle

    public func bootstrapIfNeeded() {
        guard !isBootstrapped else {
            restartWorldExpansion()
            return
        }
        isBootstrapped = true
        Task {
            await loadPersistedState()
            showWorld(refresh: true, clearLocalError: false)
        }
    }

    public func loadPersistedState() async {
        do {
            let state = try await stateStore.load()
            favorites = state.favorites
            recent = state.recent
            volume = state.volume
            isMuted = state.isMuted
            allowFakeIP = state.allowFakeIp
            showMenuBarPlayer = state.showMenuBarPlayer
            enableNotifications = state.enableNotifications
            enableGlobalHotkeys = state.enableGlobalHotkeys
            appearance = state.appearance
            localError = ""

            playback.setVolume(state.volume)
            playback.setMuted(state.isMuted)
            if !state.output.isEmpty {
                playback.setOutputDevice(state.output)
            }
            hotkeys.setEnabled(state.enableGlobalHotkeys)
            syncRoutingState()
            writeNowPlayingSnapshot()
        } catch {
            localError = error.localizedDescription
        }
    }

    // MARK: - Browsing & Discovery

    public func showWorld(refresh: Bool = true, clearLocalError: Bool = true) {
        searchDebounceTask?.cancel()
        fetchTask?.cancel()
        searchText = ""
        mode = .world
        fetchError = ""
        if clearLocalError {
            localError = ""
        }
        restorePlayingCountry(focusGlobe: false)
        setResults(worldStations, preserveSelection: true)

        guard refresh else { return }
        isFetching = true
        fetchTask = Task {
            if let cached = await cache.loadWorld() {
                await MainActor.run {
                    self.worldStations = StationCatalogOps.mergeStations(
                        self.worldStations,
                        cached.stations,
                        maximum: Self.worldStationLimit
                    )
                    if self.mode == .world {
                        self.setResults(self.worldStations, preserveSelection: true)
                    }
                    self.isFetching = false
                    self.restartWorldExpansion()
                }
                if cached.isFresh {
                    return
                }
                // Stale cache: refresh quietly in background.
                if let fresh = try? await client.fetchWorld() {
                    await cache.saveWorld(fresh)
                    await MainActor.run {
                        self.worldStations = StationCatalogOps.mergeStations(
                            self.worldStations,
                            fresh,
                            maximum: Self.worldStationLimit
                        )
                        if self.mode == .world {
                            self.setResults(self.worldStations, preserveSelection: true)
                        }
                    }
                }
                return
            }

            do {
                let stations = try await client.fetchWorld()
                try Task.checkCancellation()
                await cache.saveWorld(stations)
                self.worldStations = StationCatalogOps.mergeStations(
                    self.worldStations,
                    stations,
                    maximum: Self.worldStationLimit
                )
                if self.mode == .world {
                    self.setResults(self.worldStations, preserveSelection: true)
                }
                self.fetchError = ""
                self.isFetching = false
                self.restartWorldExpansion()
            } catch is CancellationError {
                return
            } catch {
                self.isFetching = false
                self.fetchError = self.displayStations.isEmpty
                    ? "Radio Browser is unavailable. Try again shortly."
                    : "Showing cached stations · Radio Browser is unavailable"
            }
        }
    }

    public func showFavorites() {
        searchDebounceTask?.cancel()
        fetchTask?.cancel()
        searchText = ""
        mode = .favorites
        fetchError = ""
        localError = ""
        restorePlayingCountry(focusGlobe: true)
        selectFirstIfNeeded()
    }

    public func showRecent() {
        searchDebounceTask?.cancel()
        fetchTask?.cancel()
        searchText = ""
        mode = .recent
        fetchError = ""
        localError = ""
        restorePlayingCountry(focusGlobe: true)
        selectFirstIfNeeded()
    }

    public func handleSearchEdited(_ newText: String) {
        let bounded = String(newText.prefix(128))
        if searchText != bounded {
            searchText = bounded
        }
        let trimmed = bounded.trimmingCharacters(in: .whitespacesAndNewlines)
        searchDebounceTask?.cancel()
        if trimmed.isEmpty {
            showWorld(refresh: false)
            return
        }
        // Instant local cached preview
        restorePlayingCountry(focusGlobe: false)
        fetchError = ""
        mode = .search(query: trimmed)
        let localMatches = StationCatalogOps.searchStations(
            worldStations,
            query: trimmed,
            maximum: 150,
            countryNames: atlas.searchLookup
        )
        setResults(localMatches, preserveSelection: false)

        searchDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self.executeLiveSearch(trimmed)
        }
    }

    public func submitSearch() {
        searchDebounceTask?.cancel()
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            showWorld(refresh: false)
            return
        }
        executeLiveSearch(trimmed)
    }

    private func executeLiveSearch(_ query: String) {
        fetchTask?.cancel()
        mode = .search(query: query)
        isFetching = true
        fetchError = ""

        fetchTask = Task {
            do {
                let live = try await client.search(query: query, countryLookup: atlas.searchLookup)
                try Task.checkCancellation()
                guard case .search(let activeQuery) = self.mode, activeQuery == query else { return }
                self.setResults(live, preserveSelection: true)
                self.isFetching = false
                self.fetchError = ""
            } catch is CancellationError {
                return
            } catch {
                guard case .search(let activeQuery) = self.mode, activeQuery == query else { return }
                self.isFetching = false
                self.fetchError = self.displayStations.isEmpty
                    ? "Radio Browser is unavailable. Try again shortly."
                    : "Showing cached stations · Radio Browser is unavailable"
            }
        }
    }

    public func browseCountry(code: String, name: String? = nil) {
        let upper = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard upper.range(of: #"^[A-Z]{2}$"#, options: .regularExpression) != nil else { return }
        let resolvedName = (name?.isEmpty == false ? name! : atlas.countryName(for: upper))

        searchDebounceTask?.cancel()
        fetchTask?.cancel()

        let cachedFromWorld = StationCatalogOps.stationsForCountry(worldStations, code: upper)
        worldStations = StationCatalogOps.prioritizeStations(
            cachedFromWorld,
            worldStations,
            maximum: Self.worldStationLimit
        )
        mode = .country(code: upper, name: resolvedName)
        activeCountryCode = upper
        activeCountryName = resolvedName
        searchText = resolvedName
        fetchError = ""
        setResults(cachedFromWorld, preserveSelection: false)
        focusCountryOnGlobe(upper)

        isFetching = true
        fetchTask = Task {
            if let cached = await cache.loadCountry(code: upper) {
                await MainActor.run {
                    self.applyCountryStations(code: upper, stations: cached.stations)
                    self.isFetching = false
                }
                if cached.isFresh { return }
                if let refreshed = try? await client.fetchCountry(code: upper) {
                    await cache.saveCountry(code: upper, stations: refreshed)
                    await MainActor.run {
                        self.applyCountryStations(code: upper, stations: refreshed)
                    }
                }
                return
            }

            do {
                let fetched = try await client.fetchCountry(code: upper)
                try Task.checkCancellation()
                await cache.saveCountry(code: upper, stations: fetched)
                self.applyCountryStations(code: upper, stations: fetched)
                self.isFetching = false
                self.fetchError = ""
            } catch is CancellationError {
                return
            } catch {
                self.isFetching = false
                self.fetchError = self.displayStations.isEmpty
                    ? "Radio Browser is unavailable. Try again shortly."
                    : "Showing cached stations · Radio Browser is unavailable"
            }
        }
    }

    private func applyCountryStations(code: String, stations: [Station]) {
        guard case .country(let activeCode, _) = mode, activeCode == code else { return }
        let merged = StationCatalogOps.mergeStations(results, stations, maximum: 500)
        worldStations = StationCatalogOps.prioritizeStations(
            merged,
            worldStations,
            maximum: Self.worldStationLimit
        )
        setResults(merged, preserveSelection: true)
    }

    public func tuneRandom() {
        searchDebounceTask?.cancel()
        fetchTask?.cancel()
        searchText = ""
        mode = .random
        fetchError = ""
        restorePlayingCountry(focusGlobe: false)
        setResults([], preserveSelection: false)
        isFetching = true

        var exclusions = Set<String>()
        if !playingStationUUID.isEmpty { exclusions.insert(playingStationUUID) }
        if !lastRandomUUID.isEmpty { exclusions.insert(lastRandomUUID) }
        for item in recent.prefix(30) {
            exclusions.insert(item.uuid)
        }

        fetchTask = Task {
            do {
                let randomStations = try await client.fetchRandom(excluding: exclusions)
                try Task.checkCancellation()
                guard self.mode == .random else { return }
                self.isFetching = false
                self.setResults(randomStations, preserveSelection: false)
                if let first = randomStations.first {
                    self.lastRandomUUID = first.uuid
                    self.selectedStationID = first.uuid
                    self.play(station: first)
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.mode == .random else { return }
                self.isFetching = false
                // Fallback to cached world stations if network unavailable
                let localPool = worldStations.filter { !exclusions.contains($0.uuid) }.shuffled()
                if let fallback = localPool.first ?? worldStations.randomElement() {
                    self.lastRandomUUID = fallback.uuid
                    self.setResults(Array(localPool.prefix(60)), preserveSelection: false)
                    self.selectedStationID = fallback.uuid
                    self.play(station: fallback)
                    self.fetchError = "Showing cached stations · Radio Browser is unavailable"
                } else {
                    self.fetchError = "Radio Browser is unavailable. Try again shortly."
                }
            }
        }
    }

    private func restartWorldExpansion() {
        worldExpansionMisses = 0
        worldExpandTask?.cancel()
        guard worldStations.count < Self.worldStationLimit else { return }

        worldExpandTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            while !Task.isCancelled && self.worldStations.count < Self.worldStationLimit && self.worldExpansionMisses < 3 {
                do {
                    let more = try await client.fetchWorldMore()
                    try Task.checkCancellation()
                    let merged = StationCatalogOps.mergeStations(
                        self.worldStations,
                        more,
                        maximum: Self.worldStationLimit
                    )
                    let added = merged.count - self.worldStations.count
                    if added > 0 {
                        self.worldExpansionMisses = 0
                        self.worldStations = merged
                        if self.mode == .world {
                            self.setResults(merged, preserveSelection: true)
                        }
                        try? await Task.sleep(for: .milliseconds(1600))
                    } else {
                        self.worldExpansionMisses += 1
                        try? await Task.sleep(for: .seconds(5))
                    }
                } catch is CancellationError {
                    return
                } catch {
                    self.worldExpansionMisses += 1
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
    }

    // MARK: - Playback & Queue

    public func activateMapStation(_ station: Station) {
        if displayStations.contains(where: { $0.uuid == station.uuid }) {
            selectedStationID = station.uuid
            keyboardSelectionVisible = false
            play(station: station)
            return
        }
        if worldStations.contains(where: { $0.uuid == station.uuid }) {
            showWorld(refresh: false)
            selectedStationID = station.uuid
            keyboardSelectionVisible = false
            play(station: station)
        }
    }

    public func playSelected() {
        guard let station = selectedStation else { return }
        play(station: station)
    }

    public func play(station: Station) {
        selectedStationID = station.uuid
        let catalog = displayStations.isEmpty ? [station] : displayStations
        highlightStationCountry(station, focusGlobe: true)

        if mode == .favorites || mode == .recent {
            // Refresh saved station URLs in background before/while playing if possible, matching original.
            playback.play(station: station, inCatalog: catalog, allowFakeIP: allowFakeIP)
            Task {
                if let refreshed = try? await client.resolveStations(uuids: [station.uuid]),
                   let latest = refreshed.first, latest.url != station.url {
                    // If current attempt failed, retry with refreshed URL.
                    if self.playbackState.errorMessage != nil && self.playbackState.station?.uuid == latest.uuid {
                        self.playback.play(station: latest, inCatalog: catalog, allowFakeIP: self.allowFakeIP)
                    }
                }
            }
        } else {
            playback.play(station: station, inCatalog: catalog, allowFakeIP: allowFakeIP)
        }

        Task {
            await client.reportStationClick(uuid: station.uuid)
        }
        fetchArtwork(for: station)
    }

    public func togglePlayPause() {
        if playbackState.isActiveSession || playbackState.isStopped {
            playback.togglePlayPause()
        } else {
            playSelected()
        }
    }

    public func stopPlayback() {
        playback.stop()
    }

    public func playNext() {
        playback.playNext()
        if let station = playback.state.station {
            selectedStationID = station.uuid
            highlightStationCountry(station, focusGlobe: true)
            fetchArtwork(for: station)
        }
    }

    public func playPrevious() {
        playback.playPrevious()
        if let station = playback.state.station {
            selectedStationID = station.uuid
            highlightStationCountry(station, focusGlobe: true)
            fetchArtwork(for: station)
        }
    }

    public func resumeMostRecent() {
        if playbackState.isActiveSession {
            playback.stop()
        } else if let latest = recent.first {
            play(station: latest)
        }
    }

    public func setVolume(_ newVolume: Int) {
        let clamped = min(100, max(0, newVolume))
        guard clamped != volume else { return }
        volume = clamped
        playback.setVolume(clamped)
        volumePersistTask?.cancel()
        volumePersistTask = Task {
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            _ = try? await stateStore.setVolume(clamped)
        }
    }

    public func changeVolume(by delta: Int) {
        setVolume(volume + delta)
    }

    public func toggleMute() {
        playback.toggleMute()
        isMuted = playback.isMuted
        Task {
            _ = try? await stateStore.setMuted(isMuted)
        }
    }

    public func selectAudioOutput(_ uid: String) {
        playback.setOutputDevice(uid)
        outputMenuOpen = false
        syncRoutingState()
        Task {
            _ = try? await stateStore.setOutput(uid)
        }
    }

    public func refreshAudioOutputs() {
        routing.refreshOutputs()
        syncRoutingState()
    }

    // MARK: - Favorites, History, & Preferences

    public func toggleFavorite(_ station: Station) {
        Task {
            do {
                let updated = try await stateStore.toggleFavorite(station)
                favorites = updated.favorites
                localError = ""
            } catch {
                localError = "Favorite could not be updated"
            }
        }
    }

    public func toggleFavoriteForSelected() {
        if let station = selectedStation {
            toggleFavorite(station)
        }
    }

    public func toggleFavoriteForPlaying() {
        if let station = playingStation {
            toggleFavorite(station)
        }
    }

    public func setAppearance(_ newAppearance: AppAppearance) {
        appearance = newAppearance
        Task {
            _ = try? await stateStore.updatePreferences { $0.appearance = newAppearance }
        }
    }

    public func setShowMenuBarPlayer(_ show: Bool) {
        showMenuBarPlayer = show
        Task {
            _ = try? await stateStore.updatePreferences { $0.showMenuBarPlayer = show }
        }
    }

    public func setEnableNotifications(_ enabled: Bool) {
        enableNotifications = enabled
        if enabled {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        Task {
            _ = try? await stateStore.updatePreferences { $0.enableNotifications = enabled }
        }
    }

    public func setAllowFakeIP(_ allow: Bool) {
        allowFakeIP = allow
        Task {
            _ = try? await stateStore.updatePreferences { $0.allowFakeIp = allow }
        }
    }

    public func setEnableGlobalHotkeys(_ enabled: Bool) {
        enableGlobalHotkeys = enabled
        hotkeys.setEnabled(enabled)
        Task {
            _ = try? await stateStore.updatePreferences { $0.enableGlobalHotkeys = enabled }
        }
    }

    public func handleAutomationURL(_ url: URL) {
        guard let command = AutomationCommand.parse(url: url) else { return }
        handleAutomationCommand(command)
    }

    public func handleAutomationCommand(_ command: AutomationCommand) {
        Task {
            if !isBootstrapped {
                isBootstrapped = true
                await loadPersistedState()
                showWorld(refresh: true, clearLocalError: false)
            } else if favorites.isEmpty && recent.isEmpty {
                await loadPersistedState()
            }

            switch command {
            case .play(let uuid):
                await playStationByUUID(uuid)
            case .toggle:
                if playbackState.isActiveSession || playbackState.isStopped {
                    playback.togglePlayPause()
                } else if let candidate = recent.first ?? favorites.first ?? selectedStation {
                    play(station: candidate)
                }
            case .stop:
                stopPlayback()
            case .next:
                playNext()
            case .previous:
                playPrevious()
            case .random:
                tuneRandom()
            case .mute:
                toggleMute()
            case .open:
                onRequestShowMainWindow?()
            case .search(let query):
                onRequestShowMainWindow?()
                handleSearchEdited(query)
                submitSearch()
            }
        }
    }

    private func playStationByUUID(_ uuid: String) async {
        if let local = favorites.first(where: { $0.uuid == uuid }) {
            mode = .favorites
            play(station: local)
            return
        }
        if let local = recent.first(where: { $0.uuid == uuid }) {
            mode = .recent
            play(station: local)
            return
        }
        if let local = worldStations.first(where: { $0.uuid == uuid }) ?? displayStations.first(where: { $0.uuid == uuid }) {
            play(station: local)
            return
        }
        if let cached = await cache.loadWorld(),
           let found = cached.stations.first(where: { $0.uuid == uuid }) {
            worldStations = StationCatalogOps.mergeStations(worldStations, cached.stations, maximum: Self.worldStationLimit)
            play(station: found)
            return
        }
        if let resolved = try? await client.resolveStations(uuids: [uuid]),
           let station = resolved.first {
            play(station: station)
        }
    }

    public func writeNowPlayingSnapshot(overrideState: PlaybackState? = nil) {
        let snapshot = NowPlayingSnapshot(
            playbackState: overrideState ?? playbackState,
            track: trackMetadata,
            volume: volume,
            isMuted: isMuted,
            route: routeSummary
        )
        snapshot.writeAtomically()
    }

    private func wireHotkeys() {
        hotkeys.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .togglePlayPause:
                if self.playbackState.isActiveSession || self.playbackState.isStopped {
                    self.playback.togglePlayPause()
                } else if let candidate = self.recent.first ?? self.favorites.first ?? self.selectedStation {
                    self.play(station: candidate)
                }
            case .stop:
                self.stopPlayback()
            case .nextStation:
                self.playNext()
            case .previousStation:
                self.playPrevious()
            case .tuneRandom:
                self.tuneRandom()
            case .toggleWindow:
                self.onRequestToggleMainWindow?()
            }
        }
    }

    public func clearCaches() {
        Task {
            await cache.clearAll()
            showWorld(refresh: true)
        }
    }

    // MARK: - Selection, Globe Focus & Clipboard

    public func moveSelection(by delta: Int) {
        let rows = displayStations
        guard !rows.isEmpty else { return }
        keyboardSelectionVisible = true
        if let currentID = selectedStationID,
           let idx = rows.firstIndex(where: { $0.uuid == currentID }) {
            let nextIdx = (idx + delta + rows.count) % rows.count
            selectedStationID = rows[nextIdx].uuid
        } else {
            selectedStationID = (delta < 0 ? rows.last : rows.first)?.uuid
        }
    }

    public func selectStation(_ station: Station, fromKeyboard: Bool = false) {
        selectedStationID = station.uuid
        keyboardSelectionVisible = fromKeyboard
    }

    public func zoomInGlobe() {
        globeCommand = GlobeCommand(.zoomIn)
    }

    public func zoomOutGlobe() {
        globeCommand = GlobeCommand(.zoomOut)
    }

    public func resetGlobeView() {
        globeCommand = GlobeCommand(.resetView)
    }

    public func toggleControlsHelp() {
        helpVisible.toggle()
        outputMenuOpen = false
    }

    public func copyTrackToClipboard() {
        let text = trackMetadata.copyText
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        trackCopied = true
        trackCopiedTask?.cancel()
        trackCopiedTask = Task {
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self.trackCopied = false
        }
    }

    public func emptyStateText() -> String {
        if !fetchError.isEmpty { return fetchError }
        if !localError.isEmpty { return localError }
        switch mode {
        case .favorites:
            return "No favorites yet. Select a station and press F."
        case .recent:
            return "No listening history yet."
        case .search(let query):
            return "No stations match \"\(query)\"."
        case .country(_, let name):
            return "No working stations found in \(name)."
        case .world, .random:
            return "No working stations found."
        }
    }

    // MARK: - Helpers

    private func setResults(_ next: [Station], preserveSelection: Bool) {
        let prior = preserveSelection ? selectedStationID : nil
        results = next
        if let prior, next.contains(where: { $0.uuid == prior }) {
            selectedStationID = prior
        } else {
            selectedStationID = next.first?.uuid
        }
    }

    private func selectFirstIfNeeded() {
        let rows = displayStations
        if let current = selectedStationID, rows.contains(where: { $0.uuid == current }) {
            return
        }
        selectedStationID = rows.first?.uuid
    }

    private func highlightStationCountry(_ station: Station?, focusGlobe: Bool) {
        guard let station else {
            activeCountryCode = ""
            activeCountryName = ""
            return
        }
        let code = station.countryCode.uppercased()
        activeCountryCode = code
        activeCountryName = station.country.isEmpty ? atlas.countryName(for: code) : station.country

        guard focusGlobe else { return }
        if let coord = station.coordinate {
            globeCommand = GlobeCommand(.focusCoordinate(latitude: coord.latitude, longitude: coord.longitude))
        } else if !code.isEmpty {
            focusCountryOnGlobe(code)
        }
    }

    private func focusCountryOnGlobe(_ code: String) {
        if let centre = GlobeMath.countryCentre(features: atlas.features, code: code) {
            globeCommand = GlobeCommand(.focusCoordinate(latitude: centre.latitude, longitude: centre.longitude))
        }
    }

    private func restorePlayingCountry(focusGlobe: Bool) {
        if let playing = playingStation {
            highlightStationCountry(playing, focusGlobe: focusGlobe)
        } else {
            activeCountryCode = ""
            activeCountryName = ""
        }
    }

    private func fetchArtwork(for station: Station) {
        artworkTask?.cancel()
        playingArtwork = nil
        guard !station.favicon.isEmpty else { return }
        let uuid = station.uuid
        let url = station.favicon
        let allowFake = allowFakeIP
        artworkTask = Task {
            let data = await cache.cachedOrFetchFavicon(urlString: url, allowFakeIP: allowFake)
            guard !Task.isCancelled else { return }
            guard self.playbackState.station?.uuid == uuid else { return }
            if let data, let image = NSImage(data: data) {
                self.playingArtwork = image
                self.playback.updateArtwork(data, forStationUUID: uuid)
            }
        }
    }

    private func wirePlaybackCallbacks() {
        playback.onStateChanged = { [weak self] nextState in
            guard let self else { return }
            let previousUUID = self.playbackState.station?.uuid
            self.playbackState = nextState
            self.writeNowPlayingSnapshot()
            if let station = nextState.station, nextState.isActiveSession, station.uuid != previousUUID {
                if self.displayStations.contains(where: { $0.uuid == station.uuid }) {
                    self.selectedStationID = station.uuid
                }
                self.highlightStationCountry(station, focusGlobe: true)
                self.fetchArtwork(for: station)
            }
            if case .failed(let station, let message, _) = nextState, self.enableNotifications {
                self.sendNotification(title: station.displayName, body: message)
            }
        }

        playback.onQueueChanged = { [weak self] queue in
            self?.queueCount = queue.count
        }

        playback.onMetadataChanged = { [weak self] meta in
            self?.trackMetadata = meta
            self?.writeNowPlayingSnapshot()
        }

        playback.onVolumeChanged = { [weak self] vol, muted in
            self?.volume = vol
            self?.isMuted = muted
            self?.writeNowPlayingSnapshot()
        }

        playback.onStationLoaded = { [weak self] station in
            guard let self else { return }
            Task {
                if let updated = try? await self.stateStore.recordPlayed(station) {
                    self.recent = updated.recent
                }
            }
        }

        routing.onRoutesChanged = { [weak self] in
            self?.syncRoutingState()
            self?.writeNowPlayingSnapshot()
        }
    }

    private func syncRoutingState() {
        routeSummary = routing.activeSummary
        outputChoices = routing.outputChoices
    }

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
