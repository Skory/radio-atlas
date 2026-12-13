import AppKit
import RadioAtlasCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public var onReopenMainWindow: (() -> Void)?
    public var onOpenURLs: (([URL]) -> Void)?
    public var onWillTerminate: (() -> Void)?
    private var pendingURLs: [URL] = []

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if let idx = CommandLine.arguments.firstIndex(of: "--render-verification-snapshots"),
           idx + 1 < CommandLine.arguments.count {
            let outputDir = URL(fileURLWithPath: CommandLine.arguments[idx + 1], isDirectory: true)
            renderVerificationSnapshots(to: outputDir)
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--verify-live-integration") {
            Task { @MainActor in
                let ok = await runLiveIntegrationVerification()
                exit(ok ? 0 : 1)
            }
            return
        }
        NSApp.setActivationPolicy(.regular)
        if !pendingURLs.isEmpty, let handler = onOpenURLs {
            let urls = pendingURLs
            pendingURLs.removeAll()
            handler(urls)
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        if let handler = onOpenURLs {
            handler(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }

    public func flushPendingURLs() {
        guard !pendingURLs.isEmpty, let handler = onOpenURLs else { return }
        let urls = pendingURLs
        pendingURLs.removeAll()
        handler(urls)
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep background audio playback and menu-bar controls alive when windows close.
        return false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            onReopenMainWindow?()
        }
        return true
    }

    private func renderVerificationSnapshots(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let atlas = try? CountryAtlas.loadBundled() else {
            fputs("Failed to load bundled country atlas\n", stderr)
            return
        }

        // Synthesize realistic geo stations across US, Europe, South America, Asia so we can inspect alignment.
        var stations: [Station] = []
        let codes = ["US", "CA", "GB", "FR", "DE", "ES", "IT", "BR", "JP", "AU", "IN", "MX", "NL", "SE", "NO", "AR"]
        for i in 0..<1600 {
            let code = codes[i % codes.count]
            let uuid = String(format: "%08x-0000-4000-8000-%012x", i + 1, i + 100)
            if let coord = GlobeMath.estimatedCountryLocation(features: atlas.features, code: code, key: uuid) {
                stations.append(Station(
                    uuid: uuid,
                    name: "Station \(i)",
                    url: "https://example.org/\(i)",
                    country: atlas.countryName(for: code),
                    countryCode: code,
                    latitude: coord.latitude,
                    longitude: coord.longitude
                ))
            }
        }
        // Add NYC, London, Tokyo exact landmarks to verify exact pixel alignment with coastlines!
        let nyc = Station(uuid: "landmark-nyc-000000000001", name: "WQXR New York", url: "https://nyc.example", country: "United States", countryCode: "US", latitude: 40.7128, longitude: -74.0060)
        let london = Station(uuid: "landmark-lon-000000000002", name: "BBC Radio 6", url: "https://lon.example", country: "United Kingdom", countryCode: "GB", latitude: 51.5074, longitude: -0.1278)
        let paris = Station(uuid: "landmark-par-000000000003", name: "FIP Paris", url: "https://par.example", country: "France", countryCode: "FR", latitude: 48.8566, longitude: 2.3522)
        stations.insert(contentsOf: [nyc, london, paris], at: 0)

        let size = CGSize(width: 780, height: 680)

        // 1. Dark theme focused on Americas/Atlantic like original/preview.png
        let darkGlobe = GlobeContainerView(frame: NSRect(origin: .zero, size: size))
        darkGlobe.update(
            countries: atlas.features,
            stations: stations,
            selectedStation: nyc,
            isPlayingSelected: true,
            activeCountryCode: "US",
            theme: .dark
        )
        darkGlobe.setCenterForTesting(latitude: 30.0, longitude: -60.0, scale: 1.0)
        if let img = darkGlobe.renderCompositeImage(size: size) {
            savePNG(img, to: dir.appendingPathComponent("globe-dark.png"))
        }

        // 2. Light theme matching original/after-light.png (Atlantic/Europe/East Coast)
        let lightGlobe = GlobeContainerView(frame: NSRect(origin: .zero, size: size))
        lightGlobe.update(
            countries: atlas.features,
            stations: [nyc, london, paris],
            selectedStation: nyc,
            isPlayingSelected: false,
            activeCountryCode: "",
            theme: .light
        )
        lightGlobe.setCenterForTesting(latitude: 24.0, longitude: -25.0, scale: 1.0)
        if let img = lightGlobe.renderCompositeImage(size: size) {
            savePNG(img, to: dir.appendingPathComponent("globe-light.png"))
        }
    }

    private func savePNG(_ image: NSImage, to url: URL) {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }

    private func runLiveIntegrationVerification() async -> Bool {
        do {
            let atlas = try CountryAtlas.loadBundled()
            print("VERIFY atlas_features=\(atlas.features.count) search_aliases=\(atlas.searchLookup.count)")
            guard atlas.features.count >= 170 else { return false }

            let client = RadioBrowserClient()
            let world = try await client.fetchWorld()
            print("VERIFY live_world_stations=\(world.count)")
            guard world.count >= 100 else { return false }

            let search = try await client.search(query: "classic", countryLookup: atlas.searchLookup)
            print("VERIFY live_search_classic=\(search.count)")
            guard !search.isEmpty else { return false }

            let us = try await client.fetchCountry(code: "US")
            print("VERIFY live_country_US=\(us.count)")
            guard !us.isEmpty else { return false }

            let random = try await client.fetchRandom(excluding: [])
            print("VERIFY live_random=\(random.count)")
            guard !random.isEmpty else { return false }

            // Test real AVPlayer live stream readiness (muted) on top discovered MP3/AAC stations.
            let controller = AudioPlaybackController()
            controller.setVolume(0)
            controller.setMuted(true)
            let candidates = world.filter { ["MP3", "AAC", "AAC+"].contains($0.codec.uppercased()) }.prefix(5)
            var streamReady = false
            for candidate in candidates {
                controller.play(station: candidate, inCatalog: Array(world.prefix(50)))
                for _ in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(200))
                    if controller.state.isPlaying {
                        print("VERIFY live_stream_playing=\"\(candidate.displayName)\" codec=\(candidate.codec) url=\(candidate.url)")
                        streamReady = true
                        break
                    }
                    if controller.state.errorMessage != nil {
                        break
                    }
                }
                if streamReady { break }
            }
            let routeSummary = controller.routingManager.activeSummary
            print("VERIFY audio_outputs=\(controller.routingManager.outputChoices.count) active_route=\"\(routeSummary.destinationName)\" airplay_multi_route=\(routeSummary.isMultiRouteAvailable)")
            controller.stop()
            return streamReady
        } catch {
            fputs("VERIFY error: \(error)\n", stderr)
            return false
        }
    }
}
