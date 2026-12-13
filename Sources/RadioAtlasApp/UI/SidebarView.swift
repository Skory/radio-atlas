import SwiftUI
import RadioAtlasCore

public struct SidebarView: View {
    @Bindable var store: AppStore
    let theme: AtlasTheme

    public var body: some View {
        VStack(spacing: 0) {
            // Tabs row matching original RadioAtlas.qml
            HStack(spacing: 4) {
                tabButton(title: "World", isActive: store.mode.activeTab == .world) {
                    store.showWorld(refresh: store.worldStations.isEmpty)
                }
                tabButton(title: "Favorites", isActive: store.mode.activeTab == .favorites) {
                    store.showFavorites()
                }
                tabButton(title: "Recent", isActive: store.mode.activeTab == .recent) {
                    store.showRecent()
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(theme.faint)
                    .frame(height: 1)
            }

            // Active context pill for country or search browsing
            if case .country(_, let name) = store.mode {
                HStack(spacing: 6) {
                    Text(name.uppercased())
                        .font(AtlasFonts.captionBold)
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                    Spacer()
                    Button("All stations") {
                        store.showWorld(refresh: false)
                    }
                    .buttonStyle(.plain)
                    .font(AtlasFonts.caption)
                    .foregroundStyle(theme.dim)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(theme.accent.opacity(0.08))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.faint).frame(height: 1)
                }
            }

            // Virtualized station list
            ZStack {
                if store.displayStations.isEmpty {
                    if store.isFetching && store.mode.isRemote {
                        Text("LOADING STATIONS")
                            .font(AtlasFonts.caption)
                            .foregroundStyle(theme.dim)
                    } else {
                        Text(store.emptyStateText())
                            .font(AtlasFonts.body)
                            .foregroundStyle((!store.fetchError.isEmpty || !store.localError.isEmpty) ? theme.urgent : theme.dim)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(store.displayStations) { station in
                                    StationRowView(
                                        station: station,
                                        isPlaying: store.playingStationUUID == station.uuid,
                                        isKeyboardSelected: store.keyboardSelectionVisible && store.selectedStationID == station.uuid,
                                        isFavorite: store.isFavorite(station.uuid),
                                        theme: theme,
                                        onPlay: {
                                            store.selectStation(station, fromKeyboard: false)
                                            store.play(station: station)
                                        },
                                        onToggleFavorite: {
                                            store.toggleFavorite(station)
                                        }
                                    )
                                    .id(station.uuid)
                                }
                            }
                        }
                        .onChange(of: store.selectedStationID) { _, nextID in
                            if let nextID, store.keyboardSelectionVisible {
                                withAnimation(.easeOut(duration: 0.12)) {
                                    proxy.scrollTo(nextID, anchor: .center)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Docked bottom player panel
            PlayerPanelView(store: store, theme: theme)
        }
        .background(theme.sidebarBackground)
    }

    private func tabButton(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(title)
                    .font(AtlasFonts.caption)
                    .foregroundStyle(isActive ? theme.foreground : theme.dim)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                Spacer(minLength: 0)
                Rectangle()
                    .fill(isActive ? theme.accent : Color.clear)
                    .frame(height: 2)
            }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct StationRowView: View {
    let station: Station
    let isPlaying: Bool
    let isKeyboardSelected: Bool
    let isFavorite: Bool
    let theme: AtlasTheme
    let onPlay: () -> Void
    let onToggleFavorite: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                Text(station.displayName)
                    .font(isPlaying ? AtlasFonts.bodyBold : AtlasFonts.body)
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(station.detailsLine(tagLimit: 2))
                    .font(AtlasFonts.caption)
                    .foregroundStyle(theme.dim)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onPlay)

            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 13))
                    .foregroundStyle(isFavorite ? theme.favorite : theme.foreground.opacity(0.65))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(isFavorite ? "Remove favorite" : "Add favorite")
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
        .background(rowFill)
        .overlay(alignment: .leading) {
            if isPlaying || isKeyboardSelected {
                Rectangle()
                    .fill(theme.accent)
                    .frame(width: 2)
            }
        }
        .overlay {
            if isKeyboardSelected && !isPlaying && !isHovered {
                Rectangle()
                    .stroke(theme.accent, lineWidth: 1)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.faint)
                .frame(height: 1)
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var rowFill: Color {
        if isPlaying { return theme.selectedRowFill }
        if isHovered { return theme.hoverRowFill }
        return Color.clear
    }
}
