import SwiftUI
import RadioAtlasCore

public struct PlayerPanelView: View {
    @Bindable var store: AppStore
    let theme: AtlasTheme

    @State private var isHoveringTrack = false
    @State private var isDraggingVolume = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top section: artwork, station title, track metadata, status, favorite star
            HStack(alignment: .top, spacing: 10) {
                if let artwork = store.playingArtwork, store.playbackState.isActiveSession {
                    Image(nsImage: artwork)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(stationHeadingText)
                        .font(store.playbackState.isActiveSession ? AtlasFonts.bodyBold : AtlasFonts.body)
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if store.playbackState.isActiveSession && !store.trackMetadata.isEmpty {
                        Button(action: { store.copyTrackToClipboard() }) {
                            HStack(spacing: 4) {
                                Text(store.trackCopied ? "Copied: \(store.trackMetadata.copyText)" : store.trackMetadata.displayLine)
                                    .font(AtlasFonts.bodySmall)
                                    .foregroundStyle(store.trackCopied ? theme.accent : theme.foreground.opacity(0.9))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            isHoveringTrack = hovering
                            if hovering { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
                        }
                        .onDisappear {
                            if isHoveringTrack {
                                isHoveringTrack = false
                                NSCursor.arrow.set()
                            }
                        }
                        .help("Copy: \(store.trackMetadata.copyText)")
                    }

                    HStack(spacing: 6) {
                        Text(statusLineText)
                            .font(AtlasFonts.caption)
                            .foregroundStyle(hasError ? theme.urgent : theme.dim)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if store.routeSummary.isRemoteAirPlay {
                            HStack(spacing: 3) {
                                Image(systemName: "airplayaudio")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(store.routeSummary.destinationName)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let activeStation = store.playingStation {
                    let fav = store.isFavorite(activeStation.uuid)
                    Button(action: { store.toggleFavorite(activeStation) }) {
                        Image(systemName: fav ? "star.fill" : "star")
                            .font(.system(size: 13))
                            .foregroundStyle(fav ? theme.favorite : theme.foreground.opacity(0.75))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help(fav ? "Remove playing station from favorites" : "Add playing station to favorites")
                }
            }

            // Bottom controls row: transport left, mute + volume + local outputs + native AirPlay right
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    TransportIconButton(
                        systemName: "backward.end.fill",
                        helpText: "Previous station",
                        enabled: store.queueCount > 1,
                        theme: theme
                    ) {
                        store.playPrevious()
                    }

                    TransportIconButton(
                        systemName: playPauseIconName,
                        helpText: playPauseHelpText,
                        enabled: store.selectedStation != nil || store.playbackState.station != nil,
                        theme: theme
                    ) {
                        store.togglePlayPause()
                    }

                    TransportIconButton(
                        systemName: "forward.end.fill",
                        helpText: "Next station",
                        enabled: store.queueCount > 1,
                        theme: theme
                    ) {
                        store.playNext()
                    }

                    TransportIconButton(
                        systemName: "stop.fill",
                        helpText: "Stop",
                        enabled: store.playbackState.isActiveSession,
                        theme: theme
                    ) {
                        store.stopPlayback()
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    TransportIconButton(
                        systemName: (store.isMuted || store.volume == 0) ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        helpText: store.isMuted ? "Unmute (M)" : "Mute (M)",
                        enabled: true,
                        isActive: store.isMuted,
                        theme: theme
                    ) {
                        store.toggleMute()
                    }

                    AtlasVolumeSlider(
                        value: Binding(
                            get: { Double(store.volume) },
                            set: { store.setVolume(Int($0.rounded())) }
                        ),
                        isDragging: $isDraggingVolume,
                        theme: theme
                    )
                    .frame(minWidth: 64, idealWidth: 96, maxWidth: 120)
                    .frame(height: 22)

                    // Local CoreAudio device selector popover
                    Button(action: {
                        store.refreshAudioOutputs()
                        store.outputMenuOpen.toggle()
                    }) {
                        Image(systemName: "hifispeaker")
                            .font(.system(size: 12))
                            .foregroundStyle(store.routeSummary.selectedOutputUID.isEmpty ? theme.foreground.opacity(0.8) : theme.accent)
                            .frame(width: 22, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help("Audio output: \(store.routeSummary.destinationName)")
                    .popover(isPresented: $store.outputMenuOpen, arrowEdge: .top) {
                        AudioOutputPopover(store: store, theme: theme)
                    }

                    // Native macOS AirPlay 2 destination picker (HomePod, multi-room speaker groups, Apple TV)
                    AirPlayPickerView(
                        player: store.playback.player,
                        theme: theme,
                        isActive: store.routeSummary.isRemoteAirPlay
                    ) {
                        store.refreshAudioOutputs()
                    }
                    .frame(width: 24, height: 24)
                    .help(
                        store.routeSummary.isRemoteAirPlay
                            ? "AirPlay active: \(store.routeSummary.destinationName)"
                            : "AirPlay speakers & HomePod groups"
                    )
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(theme.playerBackground)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(theme.playerDivider)
                .frame(height: 1)
        }
    }

    private var stationHeadingText: String {
        if let station = store.playingStation {
            return station.displayName
        }
        return "Nothing playing"
    }

    private var hasError: Bool {
        store.playbackState.errorMessage != nil
    }

    private var statusLineText: String {
        switch store.playbackState {
        case .idle:
            return "Choose a signal to begin"
        case .loading:
            return "Connecting…" + queueSuffix
        case .playing:
            return "Live" + queueSuffix
        case .paused:
            return "Paused" + queueSuffix
        case .stopped:
            return "Stopped" + queueSuffix
        case .failed(_, let message, _):
            return "\(message). Play to retry, or Next."
        }
    }

    private var queueSuffix: String {
        store.queueCount > 1 ? " · \(store.queueCount) stations queued" : ""
    }

    private var playPauseIconName: String {
        switch store.playbackState {
        case .playing, .loading:
            return "pause.fill"
        default:
            return "play.fill"
        }
    }

    private var playPauseHelpText: String {
        switch store.playbackState {
        case .failed: return "Retry station"
        case .playing, .loading: return "Pause (Space)"
        default: return "Play (Space)"
        }
    }
}

public struct TransportIconButton: View {
    let systemName: String
    let helpText: String
    let enabled: Bool
    var isActive: Bool = false
    let theme: AtlasTheme
    let action: () -> Void

    @State private var isHovered = false

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isActive ? theme.accent : theme.foreground.opacity(enabled ? 0.9 : 0.35))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isHovered && enabled ? theme.hoverRowFill : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

public struct AtlasVolumeSlider: View {
    @Binding var value: Double
    @Binding var isDragging: Bool
    let theme: AtlasTheme

    @State private var isHovered = false

    public var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let progress = CGFloat(min(1, max(0, value / 100.0)))
            let knobX = progress * width

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(theme.faint)
                    .frame(height: 3)

                Capsule()
                    .fill(theme.accent)
                    .frame(width: max(0, knobX), height: 3)

                Circle()
                    .fill(theme.foreground)
                    .frame(width: 11, height: 11)
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
                    .offset(x: min(max(0, knobX - 5.5), width - 11))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        let pct = min(1, max(0, gesture.location.x / width))
                        value = Double(pct * 100.0)
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .overlay(alignment: .topLeading) {
                if isHovered || isDragging {
                    Text("\(Int(value.rounded()))%")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.dim)
                        .fixedSize()
                        .offset(x: min(max(0, knobX - 14), max(0, width - 28)), y: -15)
                        .allowsHitTesting(false)
                }
            }
        }
        .onHover { isHovered = $0 }
        .accessibilityLabel("Radio volume")
        .accessibilityValue("\(Int(value.rounded())) percent")
    }
}

public struct AudioOutputPopover: View {
    @Bindable var store: AppStore
    let theme: AtlasTheme

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("AUDIO OUTPUT")
                    .font(AtlasFonts.captionBold)
                    .foregroundStyle(theme.dim)
                Spacer()
                Text(store.routeSummary.isRemoteAirPlay ? "AirPlay" : "Local")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(store.routeSummary.isRemoteAirPlay ? theme.accent : theme.dim)
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.outputChoices) { choice in
                        let selected = choice.id == store.routeSummary.selectedOutputUID
                        Button(action: { store.selectAudioOutput(choice.id) }) {
                            HStack(spacing: 8) {
                                Image(systemName: icon(for: choice))
                                    .font(.system(size: 11))
                                    .foregroundStyle(selected ? theme.accent : theme.dim)
                                    .frame(width: 16)
                                Text(choice.name)
                                    .font(AtlasFonts.bodySmall)
                                    .foregroundStyle(theme.foreground)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(theme.accent)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(selected ? theme.selectedRowFill : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 240)

            Divider()

            Text("Use the AirPlay icon beside volume for HomePod & multi-room speaker groups.")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(theme.dim)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
        }
        .padding(8)
        .frame(width: 280)
        .background(theme.windowBackground)
    }

    private func icon(for route: AudioRouteInfo) -> String {
        switch route.kind {
        case .airPlay: return "airplayaudio"
        case .bluetooth: return "headphones"
        case .usb: return "cable.connector"
        case .hdmi: return "display"
        case .local, .unknown: return "speaker.wave.2"
        }
    }
}
