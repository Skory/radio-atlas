import Foundation
import AVFoundation
import AppKit
import MediaPlayer

@MainActor
public final class AudioPlaybackController: NSObject {
    /// Exposed for direct binding to AVKit's AVRoutePickerView (`pickerView.player = controller.player`).
    public let player: AVPlayer
    public let routingManager: AudioRoutingManager

    public private(set) var state: PlaybackState = .idle {
        didSet {
            if state != oldValue {
                onStateChanged?(state)
                publishNowPlayingInfo()
            }
        }
    }

    public private(set) var queue: PlaybackQueue = PlaybackQueue() {
        didSet {
            onQueueChanged?(queue)
        }
    }

    public private(set) var trackMetadata: TrackMetadata = TrackMetadata() {
        didSet {
            if trackMetadata != oldValue {
                onMetadataChanged?(trackMetadata)
                publishNowPlayingInfo()
            }
        }
    }

    public private(set) var volume: Int = PersistedState.defaultVolume
    public private(set) var isMuted: Bool = false
    public private(set) var currentArtworkData: Data?

    public var onStateChanged: (@MainActor (PlaybackState) -> Void)?
    public var onQueueChanged: (@MainActor (PlaybackQueue) -> Void)?
    public var onMetadataChanged: (@MainActor (TrackMetadata) -> Void)?
    public var onStationLoaded: (@MainActor (Station) -> Void)?
    public var onVolumeChanged: (@MainActor (Int, Bool) -> Void)?

    private let metadataDelegate = TimedMetadataBridge()
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var externalPlaybackObservation: NSKeyValueObservation?
    nonisolated(unsafe) private var failedToEndObserver: NSObjectProtocol?
    nonisolated(unsafe) private var stalledObserver: NSObjectProtocol?
    nonisolated(unsafe) private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []
    private var loadTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var stabilityResetTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var hasLoadedCurrentStation = false
    private var autoRetryUsedForCurrentStation = false
    private var allowFakeIP = false
    private var pausedDueToDeviceDisconnect = false

    public init(routingManager: AudioRoutingManager = AudioRoutingManager()) {
        self.player = AVPlayer()
        self.routingManager = routingManager
        super.init()

        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        player.volume = Float(volume) / 100.0
        player.isMuted = isMuted

        metadataDelegate.onRawTitle = { [weak self] rawTitle, generation in
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.handleIncomingStreamTitle(rawTitle)
            }
        }

        routingManager.onSelectedOutputDisconnected = { [weak self] _ in
            guard let self else { return }
            if self.state.isPlaying {
                self.pausedDueToDeviceDisconnect = true
                self.player.pause()
                if let station = self.state.station {
                    self.state = .paused(station)
                }
            }
        }
        routingManager.onSelectedOutputReconnected = { [weak self] uid in
            guard let self else { return }
            self.routingManager.applySelectedOutput(uid, to: self.player)
            if self.pausedDueToDeviceDisconnect, let station = self.state.station, self.state.isPaused {
                self.pausedDueToDeviceDisconnect = false
                self.player.play()
                self.state = .playing(station)
            }
        }

        installPlayerObservers()
        configureRemoteCommands()
    }

    deinit {
        loadTask?.cancel()
        retryTask?.cancel()
        stabilityResetTask?.cancel()
        if let obs = failedToEndObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = stalledObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        for (command, target) in remoteCommandTargets {
            command.removeTarget(target)
        }
    }

    // MARK: - Playback Commands

    public func play(station: Station, inCatalog catalog: [Station], allowFakeIP: Bool = false) {
        self.allowFakeIP = allowFakeIP
        let nextQueue = PlaybackQueue.windowed(from: catalog, startingAt: station)
        self.queue = nextQueue
        startStation(station, isRetry: false)
    }

    public func play(station: Station, allowFakeIP: Bool = false) {
        self.allowFakeIP = allowFakeIP
        if queue.currentStation?.uuid != station.uuid {
            queue = PlaybackQueue(stations: [station], currentIndex: 0)
        }
        startStation(station, isRetry: false)
    }

    public func togglePlayPause() {
        pausedDueToDeviceDisconnect = false
        switch state {
        case .playing(let station):
            player.pause()
            state = .paused(station)
        case .loading(let station):
            loadTask?.cancel()
            retryTask?.cancel()
            player.pause()
            state = .paused(station)
        case .paused(let station):
            if player.currentItem == nil {
                startStation(station, isRetry: false)
            } else {
                player.play()
                state = .playing(station)
            }
        case .failed(let station, _, _):
            startStation(station, isRetry: false)
        case .stopped(let station):
            if let station = station ?? queue.currentStation {
                startStation(station, isRetry: false)
            }
        case .idle:
            if let station = queue.currentStation {
                startStation(station, isRetry: false)
            }
        }
    }

    public func pause() {
        pausedDueToDeviceDisconnect = false
        guard let station = state.station else { return }
        if state.isPlaying || state.isLoading {
            loadTask?.cancel()
            retryTask?.cancel()
            player.pause()
            state = .paused(station)
        }
    }

    public func stop() {
        pausedDueToDeviceDisconnect = false
        loadGeneration &+= 1
        metadataDelegate.activeGeneration = loadGeneration
        loadTask?.cancel()
        retryTask?.cancel()
        stabilityResetTask?.cancel()
        clearItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        trackMetadata = TrackMetadata()
        hasLoadedCurrentStation = false
        autoRetryUsedForCurrentStation = false
        let remembered = state.station ?? queue.currentStation
        state = .stopped(remembered)
    }

    public func playNext() {
        guard let next = queue.stepNext() else { return }
        startStation(next, isRetry: false)
    }

    public func playPrevious() {
        guard let prev = queue.stepPrevious() else { return }
        startStation(prev, isRetry: false)
    }

    public func retryCurrent() {
        guard let station = state.station ?? queue.currentStation else { return }
        startStation(station, isRetry: false)
    }

    public func setVolume(_ newVolume: Int) {
        let clamped = min(100, max(0, newVolume))
        volume = clamped
        player.volume = Float(clamped) / 100.0
        onVolumeChanged?(volume, isMuted)
    }

    public func changeVolume(by delta: Int) {
        setVolume(volume + delta)
    }

    public func toggleMute() {
        setMuted(!isMuted)
    }

    public func setMuted(_ muted: Bool) {
        isMuted = muted
        player.isMuted = muted
        onVolumeChanged?(volume, isMuted)
    }

    public func setOutputDevice(_ uid: String) {
        pausedDueToDeviceDisconnect = false
        routingManager.applySelectedOutput(uid, to: player)
    }

    public func updateArtwork(_ data: Data?, forStationUUID uuid: String) {
        guard state.station?.uuid == uuid else { return }
        currentArtworkData = data
        publishNowPlayingInfo()
    }

    // MARK: - Internal Stream Lifecycle

    private func startStation(_ station: Station, isRetry: Bool) {
        pausedDueToDeviceDisconnect = false
        loadGeneration &+= 1
        let generation = loadGeneration
        metadataDelegate.activeGeneration = generation

        loadTask?.cancel()
        retryTask?.cancel()
        stabilityResetTask?.cancel()
        clearItemObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)

        if !isRetry {
            trackMetadata = TrackMetadata()
            currentArtworkData = nil
            hasLoadedCurrentStation = false
            autoRetryUsedForCurrentStation = false
        }
        state = .loading(station)

        let allowFake = self.allowFakeIP
        loadTask = Task { [weak self] in
            do {
                let playableURL = try await StreamURLResolver.resolvePlayableURL(
                    station.url,
                    allowFakeIP: allowFake
                )
                try Task.checkCancellation()
                await MainActor.run {
                    guard let self, self.loadGeneration == generation else { return }
                    self.attachAndPlay(url: playableURL, station: station, generation: generation)
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard let self, self.loadGeneration == generation else { return }
                    self.state = .failed(
                        station,
                        message: "Station could not be played",
                        detail: error.localizedDescription
                    )
                }
            }
        }
    }

    private func attachAndPlay(url: URL, station: Station, generation: UInt64) {
        let headers = [
            "User-Agent": RadioBrowserClient.userAgent,
            "Icy-MetaData": "1"
        ]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 12

        let metadataOutput = AVPlayerItemMetadataOutput(identifiers: nil)
        metadataOutput.setDelegate(metadataDelegate, queue: .main)
        item.add(metadataOutput)

        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            let status = observedItem.status
            let errorMessage = observedItem.error?.localizedDescription ?? ""
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.handleItemStatus(status, errorDetail: errorMessage, station: station, generation: generation)
            }
        }

        failedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let detail = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription ?? ""
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.handleStreamInterruption(station: station, detail: detail, generation: generation)
            }
        }

        stalledObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.handleStreamInterruption(station: station, detail: "Stream stalled", generation: generation)
            }
        }

        player.replaceCurrentItem(with: item)
        player.volume = Float(volume) / 100.0
        player.isMuted = isMuted
        player.play()
    }

    private func handleItemStatus(
        _ status: AVPlayerItem.Status,
        errorDetail: String,
        station: Station,
        generation: UInt64
    ) {
        guard loadGeneration == generation else { return }
        switch status {
        case .readyToPlay:
            if player.timeControlStatus == .playing && !state.isPaused && !state.isStopped {
                markPlaying(station, generation: generation)
            }
        case .failed:
            handleStreamInterruption(station: station, detail: errorDetail, generation: generation)
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    private func markPlaying(_ station: Station, generation: UInt64) {
        guard loadGeneration == generation, !state.isPaused, !state.isStopped else { return }
        if !hasLoadedCurrentStation {
            hasLoadedCurrentStation = true
            onStationLoaded?(station)
        }
        if !state.isPlaying {
            state = .playing(station)
        }
        if autoRetryUsedForCurrentStation {
            stabilityResetTask?.cancel()
            stabilityResetTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.loadGeneration == generation, self.state.isPlaying else { return }
                    self.autoRetryUsedForCurrentStation = false
                }
            }
        }
    }

    private func handleStreamInterruption(station: Station, detail: String, generation: UInt64) {
        guard loadGeneration == generation else { return }
        // One bounded automatic retry if an active stream drops mid-playback.
        if hasLoadedCurrentStation && !autoRetryUsedForCurrentStation {
            autoRetryUsedForCurrentStation = true
            state = .loading(station)
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.loadGeneration == generation else { return }
                    self.startStation(station, isRetry: true)
                }
            }
            return
        }

        clearItemObservers()
        player.pause()
        let message = hasLoadedCurrentStation ? "Stream disconnected" : "Station could not be played"
        state = .failed(station, message: message, detail: TextSanitizer.clean(detail, limit: 200))
    }

    private func handleIncomingStreamTitle(_ rawTitle: String) {
        guard let station = state.station else { return }
        let parsed = TrackMetadata.parse(rawTitle: rawTitle, stationName: station.displayName)
        if !parsed.isEmpty {
            trackMetadata = parsed
        }
    }

    private func installPlayerObservers() {
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            let status = observedPlayer.timeControlStatus
            let observedItem = observedPlayer.currentItem
            Task { @MainActor [weak self] in
                guard let self,
                      let station = self.state.station,
                      self.state.isActiveSession,
                      !self.state.isPaused,
                      self.state.errorMessage == nil,
                      observedItem === self.player.currentItem else { return }
                let generation = self.loadGeneration
                switch status {
                case .playing:
                    self.markPlaying(station, generation: generation)
                case .waitingToPlayAtSpecifiedRate:
                    if !self.state.isLoading {
                        self.state = .loading(station)
                    }
                case .paused:
                    break
                @unknown default:
                    break
                }
            }
        }

        externalPlaybackObservation = player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] observedPlayer, _ in
            let active = observedPlayer.isExternalPlaybackActive
            Task { @MainActor [weak self] in
                self?.routingManager.updateExternalPlaybackActive(active)
            }
        }
    }

    private func clearItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let obs = failedToEndObserver {
            NotificationCenter.default.removeObserver(obs)
            failedToEndObserver = nil
        }
        if let obs = stalledObserver {
            NotificationCenter.default.removeObserver(obs)
            stalledObserver = nil
        }
    }

    // MARK: - MediaPlayer / Now Playing Integration

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        func register(_ command: MPRemoteCommand, handler: @escaping @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            command.isEnabled = true
            let token = command.addTarget(handler: handler)
            remoteCommandTargets.append((command, token))
        }

        register(center.playCommand) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.state.isPlaying {
                    self.togglePlayPause()
                }
            }
            return .success
        }

        register(center.pauseCommand) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pause()
            }
            return .success
        }

        register(center.togglePlayPauseCommand) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.togglePlayPause()
            }
            return .success
        }

        register(center.stopCommand) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stop()
            }
            return .success
        }

        register(center.nextTrackCommand) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.playNext()
            }
            return .success
        }

        register(center.previousTrackCommand) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.playPrevious()
            }
            return .success
        }
    }

    private func publishNowPlayingInfo() {
        let infoCenter = MPNowPlayingInfoCenter.default()
        guard let station = state.station, state.isActiveSession else {
            infoCenter.nowPlayingInfo = nil
            infoCenter.playbackState = .stopped
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: trackMetadata.title.isEmpty ? station.displayName : trackMetadata.title,
            MPMediaItemPropertyArtist: trackMetadata.artist.isEmpty ? station.displayName : trackMetadata.artist,
            MPMediaItemPropertyAlbumTitle: station.country.isEmpty ? "Radio Atlas" : "\(station.displayName) · \(station.country)",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: state.isPlaying ? 1.0 : 0.0
        ]

        if let data = currentArtworkData, let image = NSImage(data: data) {
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            info[MPMediaItemPropertyArtwork] = artwork
        }

        infoCenter.nowPlayingInfo = info
        switch state {
        case .playing, .loading:
            infoCenter.playbackState = .playing
        case .paused, .failed:
            infoCenter.playbackState = .paused
        case .idle, .stopped:
            infoCenter.playbackState = .stopped
        }
    }
}

private struct SendableBox<T>: @unchecked Sendable {
    let value: T
}

private final class TimedMetadataBridge: NSObject, AVPlayerItemMetadataOutputPushDelegate, @unchecked Sendable {
    var onRawTitle: (@Sendable (String, UInt64) -> Void)?
    var activeGeneration: UInt64 = 0

    func metadataOutput(
        _ output: AVPlayerItemMetadataOutput,
        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
        from track: AVPlayerItemTrack?
    ) {
        let handler = onRawTitle
        let generation = activeGeneration
        for group in groups {
            for item in group.items {
                let boxed = SendableBox(value: item)
                Task {
                    if let text = try? await boxed.value.load(.stringValue), !text.isEmpty {
                        handler?(text, generation)
                    }
                }
            }
        }
    }
}
