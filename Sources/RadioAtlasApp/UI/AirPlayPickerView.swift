import SwiftUI
import AVKit
import AVFoundation

/// Native macOS AirPlay 2 destination picker bound directly to AVPlayer.
/// Presents HomePod, HomePod mini, Apple Home multi-room speaker groups, Apple TV, and AirPlay 2 receivers.
public struct AirPlayPickerView: NSViewRepresentable {
    public let player: AVPlayer
    public let theme: AtlasTheme
    public let isActive: Bool
    public let onRoutesDismissed: () -> Void

    public init(
        player: AVPlayer,
        theme: AtlasTheme,
        isActive: Bool,
        onRoutesDismissed: @escaping () -> Void = {}
    ) {
        self.player = player
        self.theme = theme
        self.isActive = isActive
        self.onRoutesDismissed = onRoutesDismissed
    }

    public func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: NSRect(x: 0, y: 0, width: 26, height: 24))
        picker.player = player
        picker.isRoutePickerButtonBordered = false
        picker.delegate = context.coordinator
        applyColors(to: picker)
        return picker
    }

    public func updateNSView(_ nsView: AVRoutePickerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        context.coordinator.onRoutesDismissed = onRoutesDismissed
        applyColors(to: nsView)
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onRoutesDismissed: onRoutesDismissed)
    }

    private func applyColors(to picker: AVRoutePickerView) {
        let normalColor = isActive ? theme.accentNS : theme.textNS.withAlphaComponent(0.85)
        picker.setRoutePickerButtonColor(normalColor, for: .normal)
        picker.setRoutePickerButtonColor(theme.accentNS, for: .normalHighlighted)
        picker.setRoutePickerButtonColor(theme.accentNS, for: .active)
        picker.setRoutePickerButtonColor(theme.accentNS, for: .activeHighlighted)
    }

    public final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onRoutesDismissed: () -> Void

        init(onRoutesDismissed: @escaping () -> Void) {
            self.onRoutesDismissed = onRoutesDismissed
        }

        public func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            onRoutesDismissed()
        }
    }
}
