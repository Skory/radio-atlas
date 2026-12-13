import SwiftUI
import AppKit
import RadioAtlasCore

@main
struct RadioAtlasApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppStore()

    var body: some Scene {
        Window("Radio Atlas", id: "main") {
            MainView(store: store)
                .onAppear {
                    configureMainWindow()
                }
                .onOpenURL { url in
                    store.handleAutomationURL(url)
                }
        }
        .defaultSize(width: 1180, height: 760)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .handlesExternalEvents(matching: ["*"])
        .commands {
            RadioAtlasCommands(store: store)
        }

        Window("Mini Player", id: "mini-player") {
            MiniPlayerHostView(store: store)
        }
        .defaultSize(width: 390, height: 158)
        .windowResizability(.contentSize)

        MenuBarExtra(
            isInserted: Binding(
                get: { store.showMenuBarPlayer },
                set: { store.setShowMenuBarPlayer($0) }
            )
        ) {
            MenuBarContentView(store: store)
        } label: {
            Image(systemName: store.playbackState.isPlaying ? "globe.americas.fill" : "globe")
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(store: store)
        }
    }

    private func configureMainWindow() {
        let activeStore = store
        appDelegate.onReopenMainWindow = {
            if let mainWindow = NSApp.windows.first(where: { $0.title == "Radio Atlas" }) {
                mainWindow.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        appDelegate.onOpenURLs = { urls in
            for url in urls {
                activeStore.handleAutomationURL(url)
            }
        }
        appDelegate.onWillTerminate = {
            activeStore.hotkeys.unregisterAll()
            activeStore.writeNowPlayingSnapshot(overrideState: .stopped(activeStore.playingStation))
        }
        appDelegate.flushPendingURLs()

        activeStore.onRequestShowMainWindow = {
            if let mainWindow = NSApp.windows.first(where: { $0.title == "Radio Atlas" }) {
                mainWindow.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        activeStore.onRequestToggleMainWindow = {
            if let mainWindow = NSApp.windows.first(where: { $0.title == "Radio Atlas" }) {
                if mainWindow.isVisible && NSApp.isActive {
                    mainWindow.orderOut(nil)
                } else {
                    mainWindow.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }

        if let window = NSApp.windows.first(where: { $0.title == "Radio Atlas" }) {
            window.setFrameAutosaveName("RadioAtlasMainWindow")
            window.isRestorable = true
            window.titlebarAppearsTransparent = true
        }
    }
}

private struct MiniPlayerHostView: View {
    @Bindable var store: AppStore
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.openWindow) private var openWindow

    private var theme: AtlasTheme {
        switch store.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return AtlasTheme.resolved(for: systemScheme)
        }
    }

    var body: some View {
        MiniPlayerView(store: store, theme: theme, showOpenGlobeButton: true) {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        .frame(width: 390)
        .preferredColorScheme(store.preferredColorScheme)
    }
}

private struct MenuBarContentView: View {
    @Bindable var store: AppStore
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.openWindow) private var openWindow

    private var theme: AtlasTheme {
        switch store.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return AtlasTheme.resolved(for: systemScheme)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            MiniPlayerView(store: store, theme: theme, showOpenGlobeButton: true) {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .frame(width: 350)

            Divider()

            HStack {
                Button("Mini Player") {
                    openWindow(id: "mini-player")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.plain)
                .font(AtlasFonts.caption)
                .foregroundStyle(theme.dim)

                Spacer()

                Button("Quit Radio Atlas") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(AtlasFonts.caption)
                .foregroundStyle(theme.dim)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(theme.windowBackground)
        }
        .preferredColorScheme(store.preferredColorScheme)
    }
}

private struct RadioAtlasCommands: Commands {
    @Bindable var store: AppStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Playback") {
            Button(store.playbackState.isPlaying ? "Pause" : "Play") {
                store.togglePlayPause()
            }
            .keyboardShortcut("p", modifiers: [.command])

            Button("Stop") {
                store.stopPlayback()
            }
            .keyboardShortcut(".", modifiers: [.command])

            Divider()

            Button("Next Station") {
                store.playNext()
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command])

            Button("Previous Station") {
                store.playPrevious()
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command])

            Button("Tune Random Station") {
                store.tuneRandom()
            }
            .keyboardShortcut("r", modifiers: [.command])

            Divider()

            Button("Volume Up") {
                store.changeVolume(by: 5)
            }
            .keyboardShortcut(.upArrow, modifiers: [.command])

            Button("Volume Down") {
                store.changeVolume(by: -5)
            }
            .keyboardShortcut(.downArrow, modifiers: [.command])

            Button(store.isMuted ? "Unmute" : "Mute") {
                store.toggleMute()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
        }

        CommandMenu("Navigate") {
            Button("World") {
                store.showWorld(refresh: false)
            }
            .keyboardShortcut("1", modifiers: [.command])

            Button("Favorites") {
                store.showFavorites()
            }
            .keyboardShortcut("2", modifiers: [.command])

            Button("Recent") {
                store.showRecent()
            }
            .keyboardShortcut("3", modifiers: [.command])

            Divider()

            Button("Toggle Favorite") {
                store.toggleFavoriteForSelected()
            }
            .keyboardShortcut("d", modifiers: [.command])

            Button("Zoom In Globe") {
                store.zoomInGlobe()
            }
            .keyboardShortcut("+", modifiers: [.command])

            Button("Zoom Out Globe") {
                store.zoomOutGlobe()
            }
            .keyboardShortcut("-", modifiers: [.command])

            Button("Reset Globe View") {
                store.resetGlobeView()
            }
            .keyboardShortcut("0", modifiers: [.command])
        }

        CommandGroup(after: .windowList) {
            Button("Show Main Globe Window") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])

            Button("Show Mini Player") {
                openWindow(id: "mini-player")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
        }

        CommandGroup(replacing: .help) {
            Button("Keyboard & Mouse Controls") {
                store.toggleControlsHelp()
            }
            .keyboardShortcut("/", modifiers: [.command, .shift])
        }
    }
}
