# Radio Atlas for macOS

A native macOS internet radio player built with Swift 6, SwiftUI, Metal-backed SceneKit, and AVFoundation. Explore thousands of live radio stations on an interactive 3D Earth, route audio natively to HomePod and AirPlay 2 multi-room speaker groups, control playback globally from any app, and search saved stations from Raycast.

Inspired by and faithfully ported from [Radio Atlas for Omarchy Linux](https://github.com/AksharP5/omarchy-radio-atlas) by Akshar Patel.

## Features

- **Interactive 3D Earth (SceneKit + Metal)**: Hardware-accelerated 3D globe with Natural Earth 1:110m country geometry, dark and light themes, Fresnel atmospheric rim shading, crisp 3D graticule and country borders, GPU-batched station markers with zero drag lag, kinetic flick rotation with landing-station highlight, scroll and trackpad pinch zoom (`0.72x` to `24x`), and automatic camera focus on the active station.
- **Worldwide station discovery**: Queries the community [Radio Browser API](https://www.radio-browser.info/) with DNS mirror discovery (`all.api.radio-browser.info`), retries and failover, 24-hour disk caches for world and country lists, progressive background expansion up to 5,000 stations, instant local search preview plus parallel live search across station name, country or alias (`USA`, `UK`, ISO-2 codes), genre tags, and state/city, and random tuning that avoids recently played stations.
- **Native AVFoundation playback**: Plays MP3, AAC, ADTS, and HLS (`.m3u8`) streams and resolves `.pls`, plain `.m3u`, and `.xspf` playlists to their first playable entry. Extracts live ICY and HLS track metadata with click-to-copy, caches validated PNG/JPEG station artwork, retries transient mid-stream stalls once, preserves failed stations for manual retry or Next/Previous, and keeps playing in the background when minimized or closed.
- **AirPlay 2 and HomePod multi-room audio**: Embeds Apple's native `AVRoutePickerView` bound directly to `AVPlayer` beside the volume slider (in the main window, floating Mini Player, and Menu Bar player) to route audio to HomePod, HomePod mini, Apple Home multi-room speaker groups, Apple TV, and AirPlay 2 receivers. A companion CoreAudio picker switches local Mac output devices immediately.
- **System-wide hotkeys and media keys**: Global shortcuts (`Ctrl+Option+Space`, `Ctrl+Option+S`, and more) work from any app without Accessibility permissions via Carbon `RegisterEventHotKey`. Hardware macOS media keys and Control Center Now Playing work via `MediaPlayer`.
- **Raycast extension and URL scheme**: A bundled TypeScript Raycast extension (`raycast-extension/`) searches your liked and recent stations and controls playback via the `radioatlas://` URL scheme without stealing focus.
- **Local persistence and security**: Favorites (up to 500), listening history (up to 30), volume, mute, output choice, and preferences persist atomically to `~/Library/Application Support/RadioAtlas/state.json`. Stream and artwork requests reject non-HTTP(S) schemes, embedded credentials, and private or loopback IP addresses.

## Requirements

- **macOS 14.0 (Sonoma)** or newer
- **Apple Silicon (`arm64`)** Mac
- **Swift 6 toolchain**: Xcode Command Line Tools (`xcode-select --install`) or Xcode 16+
- **Optional (for Raycast integration)**: [Raycast](https://www.raycast.com/) and Node.js 20+

No paid Apple Developer account and no Mac App Store publication are required for local builds or installation.

## Build and install

### 1. Clone the repository

```bash
git clone https://github.com/Skory/radio-atlas.git
cd radio-atlas
```

### 2. Build `RadioAtlas.app` and the `.dmg` installer

Run the build script from the repository root:

```bash
./scripts/build-app.sh
```

What this script does:
1. Compiles the release `arm64` binary with `swift build -c release --arch arm64`.
2. Generates the macOS app icon (`AppIcon.icns`) with `scripts/generate-icon.swift`.
3. Assembles `dist/RadioAtlas.app` with bundled map data (`countries.json`, `country-search.json`), `Info.plist` (including `radioatlas://` URL registration and local-network AirPlay metadata), and `LICENSE`/`NOTICE.md`.
4. Applies a local ad-hoc signature (`codesign --force --sign -`) and verifies it with `codesign --verify --deep --strict`.
5. Builds and checksum-verifies `dist/RadioAtlas-1.0.0-arm64.dmg`.

To skip DMG creation and build only `dist/RadioAtlas.app`:

```bash
CREATE_DMG=0 ./scripts/build-app.sh
```

### 3. Install to `/Applications`

Either open `dist/RadioAtlas-1.0.0-arm64.dmg` and drag **Radio Atlas** into **Applications**, or copy the bundle from the terminal:

```bash
cp -R dist/RadioAtlas.app /Applications/
open /Applications/RadioAtlas.app
```

### 4. Updating an already-installed copy

When rebuilding after code changes, stop the running instance, replace the bundle, and refresh LaunchServices so the `radioatlas://` URL scheme points at `/Applications/RadioAtlas.app`:

```bash
./scripts/build-app.sh
pkill -x RadioAtlas || true
rm -rf /Applications/RadioAtlas.app
cp -R dist/RadioAtlas.app /Applications/RadioAtlas.app
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/RadioAtlas.app
open /Applications/RadioAtlas.app
```

### Alternative: Run directly with SwiftPM or Xcode

Run without packaging an `.app` bundle:

```bash
swift run RadioAtlas
```

Or open the project in Xcode:

```bash
open Package.swift
```

A pre-generated `RadioAtlas.xcodeproj` is also included (`python3 scripts/generate-xcodeproj.py` regenerates it after adding files).

## Optional Developer ID signing and notarization

Ad-hoc signing works locally on your Mac. To distribute `RadioAtlas.app` to other Macs without Gatekeeper warnings, sign with a Developer ID Application certificate and notarize:

```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
codesign --options runtime --timestamp --force --deep \
  --sign "Developer ID Application: Your Name (TEAMID)" dist/RadioAtlas.app
xcrun notarytool submit dist/RadioAtlas-1.0.0-arm64.dmg \
  --apple-id "you@example.com" --team-id "TEAMID" --password "@keychain:AC_PASSWORD" --wait
xcrun stapler staple dist/RadioAtlas.app
xcrun stapler staple dist/RadioAtlas-1.0.0-arm64.dmg
```

## Raycast extension

The native Raycast extension in `raycast-extension/` reads your saved stations from `~/Library/Application Support/RadioAtlas/state.json` and live status from `now-playing.json`, then controls `RadioAtlas.app` in the background through `radioatlas://`.

### Install the Raycast extension

1. Install and launch `/Applications/RadioAtlas.app` at least once so macOS registers the `radioatlas://` URL scheme.
2. Install dependencies and load the extension into Raycast:

```bash
cd raycast-extension
npm install
npm run dev
```

Once Raycast prints `ready - built extension successfully`, press `Ctrl+C` to stop the dev watcher; the extension remains installed in Raycast. Alternatively, open Raycast, run **Import Extension**, and select the `raycast-extension` directory.

### Included Raycast commands

| Command | Mode | Description |
| --- | --- | --- |
| **Search Liked & Recent Stations** | List view | Search favorites and recent history by name, country, codec, or genre tag; filter by All, Liked, or Recent; see live Now Playing; press `Enter` to play in the background (`Cmd+Enter` opens the globe). |
| **Play / Pause Radio Atlas** | No-view | Start, pause, or resume your most recent station. |
| **Stop Radio Atlas** | No-view | Stop playback immediately. |
| **Tune Random Radio Station** | No-view | Tune a random live station. |
| **Next Radio Station** | No-view | Skip to the next queued station. |
| **Previous Radio Station** | No-view | Step back to the previous station. |
| **Now Playing in Radio Atlas** | No-view | Show the current station, track, and AirPlay output in HUD and copy the track title. |

### Automation URL scheme

Any macOS launcher, Apple Shortcut, or shell script can drive `RadioAtlas.app` using `open -g` (background, no focus steal) or `open`:

```bash
open -g "radioatlas://play?uuid=<station-uuid>"
open -g "radioatlas://toggle"
open -g "radioatlas://stop"
open -g "radioatlas://next"
open -g "radioatlas://previous"
open -g "radioatlas://random"
open -g "radioatlas://mute"
open    "radioatlas://open"
open    "radioatlas://search?q=jazz"
```

## Controls and hotkeys

### Global hotkeys (work from any app)

Enabled by default with no Accessibility permissions required. Toggle them in **Settings (`Cmd+,`)**.

| Global hotkey | Action |
| --- | --- |
| `Ctrl+Option+Space` | Play, pause, or resume the most recent station |
| `Ctrl+Option+S` | Stop playback immediately |
| `Ctrl+Option+Right` | Next station |
| `Ctrl+Option+Left` | Previous station |
| `Ctrl+Option+R` | Tune a random station |
| `Ctrl+Option+G` | Show or hide the Radio Atlas globe window |

Hardware macOS media keys (`Play/Pause`, `Next`, `Previous`) also control Radio Atlas through `MPRemoteCommandCenter`.

### In-app keyboard and mouse controls

| Input | Action |
| --- | --- |
| Drag or flick globe | Rotate globe; a flick coasts and highlights the nearest visible station |
| Scroll wheel or trackpad pinch | Zoom globe (`0.72x` to `24x`) |
| `+` / `-` buttons on globe | Step zoom in or out |
| Click signal dot | Select and play station |
| Click country | Browse stations in that country |
| `/` | Focus search |
| `Up` / `Down` | Move through station list |
| `Enter` | Play selected station |
| `Space` | Play or pause |
| `R` | Tune a random station |
| `F` | Toggle favorite for selected station |
| `+` / `-` | Raise or lower radio volume |
| `M` | Mute or unmute |
| Click track title | Copy `Artist - Title` to clipboard |
| AirPlay icon | Open native macOS AirPlay 2 picker (HomePod and multi-room groups) |
| Speaker icon | Choose local Mac CoreAudio output device |
| `?` | Show or hide the controls overlay |
| `Escape` | Dismiss output menu, hide controls, or clear search |

## AirPlay 2 and HomePod routing

Click the AirPlay icon next to the volume slider in the main player, Mini Player, or Menu Bar player to open macOS's native AirPlay 2 route picker bound to `AVPlayer`:

- Select a HomePod, HomePod mini, Apple TV, or AirPlay 2 receiver.
- Select multiple AirPlay 2 speakers or an existing Apple Home speaker group where macOS exposes it.
- Switch back to Mac speakers at any time while keeping playback state and controls synchronized.
- Minimize or close the main window; audio continues running in the background and stays reachable from the Menu Bar icon, global hotkeys, media keys, and Raycast.

## Development and testing

### Project structure

```text
.
├── Package.swift                  # Swift 6 package manifest (macOS 14+)
├── RadioAtlas.xcodeproj/          # Xcode project wrapper
├── Sources/
│   ├── RadioAtlasCore/            # Pure Swift 6 domain, globe math, networking, cache, persistence, playback
│   └── RadioAtlasApp/             # SwiftUI UI, Metal SceneKit 3D globe, global hotkeys, AirPlay picker
├── Tests/
│   └── RadioAtlasCoreTests/       # Swift Testing unit suites
├── raycast-extension/             # TypeScript Raycast extension (7 commands)
└── scripts/
    ├── build-app.sh               # Release arm64 .app + codesign + verified .dmg builder
    ├── generate-icon.swift        # Generates AppIcon.icns
    ├── generate-xcodeproj.py      # Regenerates RadioAtlas.xcodeproj
    └── test.sh                    # Runs Swift Testing suite on Command Line Tools or Xcode
```

### Run automated tests

```bash
./scripts/test.sh
```

Typecheck and build the Raycast extension:

```bash
cd raycast-extension
npm run typecheck
npm run build
```

### Live verification utilities

Run live Radio Browser API discovery and muted `AVPlayer` stream checks against the packaged app:

```bash
./dist/RadioAtlas.app/Contents/MacOS/RadioAtlas --verify-live-integration
```

Render dark and light Metal 3D globe snapshots for visual inspection:

```bash
./dist/RadioAtlas.app/Contents/MacOS/RadioAtlas --render-verification-snapshots /tmp/radio-atlas-snapshots
```

## Data, privacy, and uninstall

- **Saved state**: `~/Library/Application Support/RadioAtlas/state.json` and `now-playing.json`. Malformed `state.json` files are never silently overwritten.
- **Disk caches**: `~/Library/Caches/RadioAtlas/` (world cache, country caches, validated PNG/JPEG favicons). Clear from **Settings (`Cmd+,`)**.
- **Network safety**: Station stream and artwork URLs must be `http://` or `https://` without credentials, and DNS resolution blocks private, loopback, link-local, and multicast destinations by default. Users behind a trusted TUN Fake-IP DNS proxy (`198.18.0.0/15`) can opt in under **Settings (`Cmd+,`)**.
- **Telemetry**: None. Starting a station reports an anonymous click to Radio Browser's `/json/url/<uuid>` endpoint, matching the original application.

To uninstall completely:

```bash
pkill -x RadioAtlas || true
rm -rf /Applications/RadioAtlas.app
rm -rf "$HOME/Library/Application Support/RadioAtlas"
rm -rf "$HOME/Library/Caches/RadioAtlas"
```

## License and attribution

This repository is licensed under the **Apache License, Version 2.0**. See [LICENSE](LICENSE).

Third-party notices and full attribution are preserved in [NOTICE.md](NOTICE.md):
- Original Omarchy Linux application: [Radio Atlas](https://github.com/AksharP5/omarchy-radio-atlas) by Akshar Patel (MIT License).
- Country geometry: [Natural Earth](https://www.naturalearthdata.com/) 1:110m Admin 0 Countries (public domain).
- Station directory: Community-run [Radio Browser API](https://www.radio-browser.info/).
