import SwiftUI

public struct ControlsHelpView: View {
    let theme: AtlasTheme

    private struct ControlEntry: Identifiable {
        let id = UUID()
        let input: String
        let action: String
    }

    private struct ControlSection: Identifiable {
        let id = UUID()
        let title: String
        let inputWidth: CGFloat
        let controls: [ControlEntry]
    }

    private let sections: [ControlSection] = [
        ControlSection(
            title: "KEYBOARD",
            inputWidth: 112,
            controls: [
                .init(input: "/", action: "Search"),
                .init(input: "UP / DOWN", action: "Select station"),
                .init(input: "ENTER", action: "Play selected station"),
                .init(input: "SPACE", action: "Play or pause"),
                .init(input: "R", action: "Tune randomly"),
                .init(input: "F", action: "Favorite selected station"),
                .init(input: "M", action: "Mute or unmute"),
                .init(input: "+ / -", action: "Change volume"),
                .init(input: "ESC", action: "Dismiss, clear, or hide"),
                .init(input: "?", action: "Show or hide controls")
            ]
        ),
        ControlSection(
            title: "GLOBAL HOTKEYS (ANY APP)",
            inputWidth: 112,
            controls: [
                .init(input: "⌃⌥SPACE", action: "Play, pause, or resume last"),
                .init(input: "⌃⌥S", action: "Stop playback"),
                .init(input: "⌃⌥← / →", action: "Previous / next station"),
                .init(input: "⌃⌥R", action: "Tune random station"),
                .init(input: "⌃⌥G", action: "Show or hide Radio Atlas")
            ]
        ),
        ControlSection(
            title: "MOUSE, TRACKPAD AND AIRPLAY",
            inputWidth: 132,
            controls: [
                .init(input: "DRAG / FLICK", action: "Spin globe"),
                .init(input: "SCROLL / PINCH", action: "Zoom globe"),
                .init(input: "CLICK SIGNAL", action: "Play station"),
                .init(input: "CLICK COUNTRY", action: "Browse country stations"),
                .init(input: "TRACK TITLE", action: "Copy artist and track"),
                .init(input: "AIRPLAY ICON", action: "Choose HomePod or speaker group"),
                .init(input: "SPEAKER ICON", action: "Choose local Mac audio output"),
                .init(input: "MEDIA KEYS", action: "Play, pause, previous, next"),
                .init(input: "MENU BAR", action: "Control radio in background")
            ]
        )
    ]

    public var body: some View {
        GeometryReader { geo in
            let useTwoColumns = geo.size.width >= 680
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("CONTROLS")
                        .font(AtlasFonts.title)
                        .foregroundStyle(theme.foreground)

                    if useTwoColumns {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 56, alignment: .top),
                                GridItem(.flexible(), spacing: 56, alignment: .top)
                            ],
                            alignment: .leading,
                            spacing: 28
                        ) {
                            ForEach(sections) { section in
                                sectionColumn(section)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 28) {
                            ForEach(sections) { section in
                                sectionColumn(section)
                            }
                        }
                    }
                }
                .frame(maxWidth: 920, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity)
            }
            .background(theme.windowBackground)
        }
    }

    private func sectionColumn(_ section: ControlSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(section.title)
                .font(AtlasFonts.captionBold)
                .foregroundStyle(theme.dim)
                .frame(height: 36, alignment: .leading)

            ForEach(section.controls) { item in
                HStack(spacing: 12) {
                    Text(item.input)
                        .font(AtlasFonts.captionBold)
                        .foregroundStyle(theme.foreground)
                        .frame(width: section.inputWidth, alignment: .leading)
                        .lineLimit(1)

                    Text(item.action)
                        .font(AtlasFonts.body)
                        .foregroundStyle(theme.dim)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 0)
                }
                .frame(height: 38)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.faint).frame(height: 1)
                }
            }
        }
    }
}
