import SwiftUI
import RadioAtlasCore

/// Compact mini-player used both in the floating Mini Player window and in the macOS Menu Bar Extra.
public struct MiniPlayerView: View {
    @Bindable var store: AppStore
    let theme: AtlasTheme
    let showOpenGlobeButton: Bool
    let onOpenGlobe: () -> Void

    @State private var isDraggingVolume = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header row
            HStack(spacing: 8) {
                Text("RADIO ATLAS")
                    .font(AtlasFonts.captionBold)
                    .foregroundStyle(theme.dim)

                if store.routeSummary.isRemoteAirPlay {
                    HStack(spacing: 3) {
                        Image(systemName: "airplayaudio")
                            .font(.system(size: 9))
                        Text(store.routeSummary.destinationName)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
                }

                Spacer()

                Button(action: { store.tuneRandom() }) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.foreground.opacity(0.8))
                }
                .buttonStyle(.plain)
                .help("Tune randomly (R)")

                if showOpenGlobeButton {
                    Button(action: onOpenGlobe) {
                        HStack(spacing: 4) {
                            Image(systemName: "globe")
                                .font(.system(size: 11))
                            Text("Globe")
                                .font(AtlasFonts.caption)
                        }
                        .foregroundStyle(theme.foreground)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(theme.faint, in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Station artwork + identity + track
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(theme.faint)
                        .frame(width: 42, height: 42)
                    if let artwork = store.playingArtwork, store.playbackState.isActiveSession {
                        Image(nsImage: artwork)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 42, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 16))
                            .foregroundStyle(store.playbackState.isPlaying ? theme.accent : theme.dim)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(store.playingStation?.displayName ?? "Nothing playing")
                        .font(AtlasFonts.bodyBold)
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)

                    if store.playbackState.isActiveSession && !store.trackMetadata.isEmpty {
                        Button(action: { store.copyTrackToClipboard() }) {
                            Text(store.trackCopied ? "Copied track" : store.trackMetadata.displayLine)
                                .font(AtlasFonts.bodySmall)
                                .foregroundStyle(store.trackCopied ? theme.accent : theme.foreground.opacity(0.85))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }

                    Text(miniStatusText)
                        .font(AtlasFonts.caption)
                        .foregroundStyle(store.playbackState.errorMessage != nil ? theme.urgent : theme.dim)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let active = store.playingStation {
                    let fav = store.isFavorite(active.uuid)
                    Button(action: { store.toggleFavorite(active) }) {
                        Image(systemName: fav ? "star.fill" : "star")
                            .font(.system(size: 13))
                            .foregroundStyle(fav ? theme.favorite : theme.foreground.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Transport + volume + AirPlay
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    TransportIconButton(
                        systemName: "backward.end.fill",
                        helpText: "Previous station",
                        enabled: store.queueCount > 1,
                        theme: theme
                    ) { store.playPrevious() }

                    TransportIconButton(
                        systemName: (store.playbackState.isPlaying || store.playbackState.isLoading) ? "pause.fill" : "play.fill",
                        helpText: "Play or pause",
                        enabled: store.selectedStation != nil || store.playbackState.station != nil || !store.recent.isEmpty,
                        theme: theme
                    ) {
                        if store.playbackState.isActiveSession || store.playbackState.isStopped {
                            store.togglePlayPause()
                        } else if let first = store.selectedStation ?? store.recent.first {
                            store.play(station: first)
                        }
                    }

                    TransportIconButton(
                        systemName: "forward.end.fill",
                        helpText: "Next station",
                        enabled: store.queueCount > 1,
                        theme: theme
                    ) { store.playNext() }

                    TransportIconButton(
                        systemName: "stop.fill",
                        helpText: "Stop",
                        enabled: store.playbackState.isActiveSession,
                        theme: theme
                    ) { store.stopPlayback() }
                }

                Spacer(minLength: 4)

                TransportIconButton(
                    systemName: (store.isMuted || store.volume == 0) ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    helpText: "Mute",
                    enabled: true,
                    isActive: store.isMuted,
                    theme: theme
                ) { store.toggleMute() }

                AtlasVolumeSlider(
                    value: Binding(
                        get: { Double(store.volume) },
                        set: { store.setVolume(Int($0.rounded())) }
                    ),
                    isDragging: $isDraggingVolume,
                    theme: theme
                )
                .frame(width: 86, height: 22)

                AirPlayPickerView(
                    player: store.playback.player,
                    theme: theme,
                    isActive: store.routeSummary.isRemoteAirPlay
                ) {
                    store.refreshAudioOutputs()
                }
                .frame(width: 24, height: 24)
                .help("AirPlay speakers & HomePod groups")
            }
        }
        .padding(14)
        .background(theme.windowBackground)
    }

    private var miniStatusText: String {
        switch store.playbackState {
        case .idle:
            return "Output: \(store.routeSummary.destinationName)"
        case .loading:
            return "Connecting…"
        case .playing(let station):
            let country = station.country.isEmpty ? station.countryCode : station.country
            return country.isEmpty ? "Live" : "Live · \(country)"
        case .paused:
            return "Paused"
        case .stopped:
            return "Stopped"
        case .failed(_, let message, _):
            return message
        }
    }
}
