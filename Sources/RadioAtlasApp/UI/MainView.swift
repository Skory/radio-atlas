import SwiftUI
import AppKit
import RadioAtlasCore

public struct MainView: View {
    @Bindable var store: AppStore
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.openWindow) private var openWindow
    @FocusState private var searchFocused: Bool

    @State private var keyMonitor: Any?

    private var theme: AtlasTheme {
        switch store.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return AtlasTheme.resolved(for: systemColorScheme)
        }
    }

    public var body: some View {
        GeometryReader { geo in
            let sidebarWidth = min(geo.size.width, max(260, min(390, geo.size.width * 0.36)))

            VStack(spacing: 0) {
                headerBar(totalWidth: geo.size.width)

                if store.helpVisible {
                    ControlsHelpView(theme: theme)
                } else {
                    HStack(spacing: 0) {
                        globePane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        Rectangle()
                            .fill(theme.faint)
                            .frame(width: 1)

                        SidebarView(store: store, theme: theme)
                            .frame(width: sidebarWidth)
                    }
                }
            }
            .background(theme.windowBackground)
        }
        .frame(minWidth: 800, minHeight: 560)
        .preferredColorScheme(store.preferredColorScheme)
        .onAppear {
            store.bootstrapIfNeeded()
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    // MARK: - Header Bar

    private func headerBar(totalWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text("RADIO ATLAS")
                .font(AtlasFonts.title)
                .tracking(1.2)
                .foregroundStyle(theme.foreground)
                .lineLimit(1)

            Spacer(minLength: 12)

            // Search input matching original SearchField.qml
            HStack(spacing: 6) {
                TextField(
                    "",
                    text: Binding(
                        get: { store.searchText },
                        set: { store.handleSearchEdited($0) }
                    ),
                    prompt: Text("Search station, country, or genre")
                        .foregroundStyle(theme.dim)
                )
                .textFieldStyle(.plain)
                .font(AtlasFonts.body)
                .foregroundStyle(theme.foreground)
                .focused($searchFocused)
                .onSubmit {
                    store.submitSearch()
                }

                if !store.searchText.isEmpty {
                    Button(action: {
                        store.searchText = ""
                        store.showWorld(refresh: false)
                    }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.dim)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: min(330, max(180, totalWidth * 0.30)))
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(searchFocused ? theme.hoverRowFill : theme.faint.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(searchFocused ? theme.accent : theme.faint, lineWidth: 1)
            )

            HeaderIconButton(
                systemName: "shuffle",
                helpText: "Tune randomly (R)",
                isSelected: false,
                theme: theme
            ) {
                store.tuneRandom()
            }

            HeaderIconButton(
                systemName: "pip",
                helpText: "Open Mini Player",
                isSelected: false,
                theme: theme
            ) {
                openWindow(id: "mini-player")
            }

            HeaderTextButton(
                label: "?",
                helpText: store.helpVisible ? "Hide controls (?)" : "Show controls (?)",
                isSelected: store.helpVisible,
                theme: theme
            ) {
                store.toggleControlsHelp()
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(theme.windowBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.faint)
                .frame(height: 1)
        }
    }

    // MARK: - Interactive 3D Globe Pane

    private var globePane: some View {
        GeometryReader { geo in
            ZStack {
                theme.mapBackground

                SceneKitGlobeView(
                    countries: store.atlas.features,
                    stations: store.currentGeoStations,
                    selectedStation: store.globeSelectedStation,
                    isPlayingSelected: store.playbackState.isPlaying,
                    activeCountryCode: store.activeCountryCode,
                    theme: theme,
                    command: store.globeCommand,
                    onStationActivated: { station in
                        store.activateMapStation(station)
                    },
                    onCountryActivated: { code, name in
                        store.browseCountry(code: code, name: name)
                    },
                    onInteractionStarted: {
                        store.keyboardSelectionVisible = false
                        searchFocused = false
                    },
                    onStatusChanged: { status in
                        store.globeStatus = status
                    }
                )
                .padding(10)

                // Station hover or kinetic-landing tooltip
                if let tooltipStation = activeTooltipStation, !store.globeStatus.isInteracting {
                    let isLanding = store.globeStatus.hoveredStation == nil && store.globeStatus.highlightedStation != nil
                    let anchor = isLanding ? store.globeStatus.highlightPoint : store.globeStatus.hoverPoint
                    globeTooltipView(
                        station: tooltipStation,
                        isLanding: isLanding,
                        anchor: anchor,
                        containerSize: geo.size
                    )
                }

                // Bottom-left hint / active country / error + Bottom-right zoom stack & signal count
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        Text(mapHintText)
                            .font(AtlasFonts.caption)
                            .foregroundStyle(hasMapError ? theme.urgent : theme.dim)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 12)

                        VStack(alignment: .trailing, spacing: 14) {
                            zoomControlStack

                            Text("\(store.currentGeoStations.count) signals")
                                .font(AtlasFonts.caption)
                                .foregroundStyle(theme.dim)
                                .monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
            }
        }
        .clipped()
    }

    private var activeTooltipStation: Station? {
        store.globeStatus.hoveredStation ?? store.globeStatus.highlightedStation
    }

    private func globeTooltipView(
        station: Station,
        isLanding: Bool,
        anchor: CGPoint,
        containerSize: CGSize
    ) -> some View {
        let maxW = min(280, max(120, containerSize.width - 24))
        // Account for the 10 pt padding around SceneKitGlobeView.
        let globeAnchorX = anchor.x + 10
        let globeAnchorY = anchor.y + 10
        let x = min(max(12, globeAnchorX + 14), max(12, containerSize.width - maxW - 12))
        let y = min(max(12, globeAnchorY + 14), max(12, containerSize.height - 64))

        return VStack(alignment: .leading, spacing: 2) {
            Text(
                (isLanding ? "Landed near · " : "")
                + station.displayName
                + (!isLanding && station.estimatedLocation ? " · approximate location" : "")
            )
            .font(AtlasFonts.caption)
            .foregroundStyle(theme.foreground)
            .lineLimit(1)
            .truncationMode(.tail)

            if isLanding && station.estimatedLocation {
                Text("approximate location")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.dim)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: maxW, alignment: .leading)
        .fixedSize(horizontal: true, vertical: true)
        .background(theme.mapBackground.opacity(0.94), in: RoundedRectangle(cornerRadius: 3))
        .overlay(
            RoundedRectangle(cornerRadius: 3)
                .stroke(Color(nsColor: theme.mapOutlineNS).opacity(0.5), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .offset(x: x, y: y)
        .allowsHitTesting(false)
    }

    private var zoomControlStack: some View {
        VStack(spacing: 0) {
            Button(action: { store.zoomInGlobe() }) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.globeStatus.canZoomIn ? theme.foreground : theme.dim)
                    .opacity(store.globeStatus.canZoomIn ? 1.0 : 0.4)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .disabled(!store.globeStatus.canZoomIn)
            .help("Zoom in")

            Rectangle()
                .fill(theme.faint)
                .frame(width: 34, height: 1)

            Button(action: { store.zoomOutGlobe() }) {
                Image(systemName: "minus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.globeStatus.canZoomOut ? theme.foreground : theme.dim)
                    .opacity(store.globeStatus.canZoomOut ? 1.0 : 0.4)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .disabled(!store.globeStatus.canZoomOut)
            .help("Zoom out")
        }
        .background(theme.windowBackground, in: RoundedRectangle(cornerRadius: 4))
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(theme.faint, lineWidth: 1)
        )
    }

    private var hasMapError: Bool {
        !store.fetchError.isEmpty || !store.localError.isEmpty
    }

    private var mapHintText: String {
        if !store.fetchError.isEmpty { return store.fetchError }
        if !store.localError.isEmpty { return store.localError }
        if !store.activeCountryName.isEmpty {
            return "\(store.activeCountryName) · click another country to browse"
        }
        return "Drag or flick to spin · wheel to zoom · click a signal or country"
    }

    // MARK: - Keyboard Navigation (Mirrors original RadioAtlas.qml)

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = NSApp.keyWindow, window.title == "Radio Atlas" else {
                return event
            }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option])
            guard modifiers.isEmpty else { return event }

            // Escape handling
            if event.keyCode == 53 {
                if store.outputMenuOpen {
                    store.outputMenuOpen = false
                    return nil
                }
                if searchFocused {
                    if !store.searchText.isEmpty {
                        store.searchText = ""
                        store.showWorld(refresh: false)
                    }
                    searchFocused = false
                    return nil
                }
                if store.helpVisible {
                    store.helpVisible = false
                    return nil
                }
                return event
            }

            // Let TextField consume typing while focused
            if searchFocused {
                return event
            }

            let chars = event.charactersIgnoringModifiers ?? ""
            let actualChars = event.characters ?? ""

            if store.helpVisible {
                if actualChars == "?" {
                    store.toggleControlsHelp()
                    return nil
                }
                return event
            }

            if actualChars == "?" {
                store.toggleControlsHelp()
                return nil
            }
            if chars == "/" {
                searchFocused = true
                return nil
            }
            switch event.keyCode {
            case 126: // Up arrow
                store.moveSelection(by: -1)
                return nil
            case 125: // Down arrow
                store.moveSelection(by: 1)
                return nil
            case 36, 76: // Return / Enter
                store.playSelected()
                return nil
            case 49: // Space
                store.togglePlayPause()
                return nil
            default:
                break
            }

            switch chars.lowercased() {
            case "r":
                store.tuneRandom()
                return nil
            case "f":
                store.toggleFavoriteForSelected()
                return nil
            case "m":
                store.toggleMute()
                return nil
            case "+", "=":
                store.changeVolume(by: 5)
                return nil
            case "-", "_":
                store.changeVolume(by: -5)
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

private struct HeaderIconButton: View {
    let systemName: String
    let helpText: String
    let isSelected: Bool
    let theme: AtlasTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isSelected ? theme.accent : theme.foreground.opacity(0.85))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isSelected ? theme.selectedRowFill : (isHovered ? theme.hoverRowFill : Color.clear))
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

private struct HeaderTextButton: View {
    let label: String
    let helpText: String
    let isSelected: Bool
    let theme: AtlasTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(AtlasFonts.heading)
                .foregroundStyle(isSelected ? theme.accent : theme.foreground.opacity(0.85))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isSelected ? theme.selectedRowFill : (isHovered ? theme.hoverRowFill : Color.clear))
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}
