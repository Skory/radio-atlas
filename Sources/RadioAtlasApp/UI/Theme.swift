import SwiftUI
import AppKit

public struct AtlasTheme: Equatable, Sendable {
    public let isLight: Bool

    public let windowBackground: Color
    public let sidebarBackground: Color
    public let playerBackground: Color
    public let foreground: Color
    public let dim: Color
    public let faint: Color
    public let playerDivider: Color
    public let accent: Color
    public let urgent: Color
    public let favorite: Color
    public let selectedRowFill: Color
    public let hoverRowFill: Color

    public let mapBackgroundNS: NSColor
    public let mapSphereNS: NSColor
    public let mapLandNS: NSColor
    public let mapGridNS: NSColor
    public let mapOutlineNS: NSColor
    public let mapSignalNS: NSColor
    public let accentNS: NSColor
    public let textNS: NSColor

    public var mapBackground: Color { Color(nsColor: mapBackgroundNS) }

    public static func resolved(for colorScheme: ColorScheme) -> AtlasTheme {
        colorScheme == .light ? .light : .dark
    }

    public static let dark = AtlasTheme(
        isLight: false,
        windowBackground: Color(hex: 0x0D0E12),
        sidebarBackground: Color(hex: 0x101218),
        playerBackground: Color(hex: 0x161820),
        foreground: Color(hex: 0xECEEF2),
        dim: Color(hex: 0xECEEF2).opacity(0.56),
        faint: Color(hex: 0xECEEF2).opacity(0.12),
        playerDivider: Color(hex: 0xECEEF2).opacity(0.20),
        accent: Color(hex: 0x8F8CE8),
        urgent: Color(hex: 0xF26D6D),
        favorite: Color(hex: 0xF2C94C),
        selectedRowFill: Color(hex: 0x8F8CE8).opacity(0.20),
        hoverRowFill: Color(hex: 0xECEEF2).opacity(0.06),
        mapBackgroundNS: NSColor(hex: 0x090A0C),
        mapSphereNS: NSColor(hex: 0x11151A),
        mapLandNS: NSColor(hex: 0x283039),
        mapGridNS: NSColor(hex: 0x7D8791),
        mapOutlineNS: NSColor(hex: 0x9099A3),
        mapSignalNS: NSColor(hex: 0xD9DEE3),
        accentNS: NSColor(hex: 0x8F8CE8),
        textNS: NSColor(hex: 0xF3F4F5)
    )

    public static let light = AtlasTheme(
        isLight: true,
        windowBackground: Color(hex: 0xF3F4F6),
        sidebarBackground: Color(hex: 0xF7F8FA),
        playerBackground: Color(hex: 0xECEEF2),
        foreground: Color(hex: 0x1C2026),
        dim: Color(hex: 0x1C2026).opacity(0.56),
        faint: Color(hex: 0x1C2026).opacity(0.12),
        playerDivider: Color(hex: 0x1C2026).opacity(0.20),
        accent: Color(hex: 0x2563EB),
        urgent: Color(hex: 0xD93838),
        favorite: Color(hex: 0x8A6100),
        selectedRowFill: Color(hex: 0x2563EB).opacity(0.14),
        hoverRowFill: Color(hex: 0x1C2026).opacity(0.06),
        mapBackgroundNS: NSColor(hex: 0xE7E6E1),
        mapSphereNS: NSColor(hex: 0xD2D0CA),
        mapLandNS: NSColor(hex: 0xA9AAA6),
        mapGridNS: NSColor(hex: 0x3F454A),
        mapOutlineNS: NSColor(hex: 0x3C4247),
        mapSignalNS: NSColor(hex: 0x202428),
        accentNS: NSColor(hex: 0x2563EB),
        textNS: NSColor(hex: 0x1C2026)
    )
}

public enum AtlasFonts {
    public static let title = Font.system(size: 14, weight: .bold, design: .monospaced)
    public static let heading = Font.system(size: 13, weight: .semibold, design: .monospaced)
    public static let body = Font.system(size: 12.5, weight: .regular, design: .monospaced)
    public static let bodyBold = Font.system(size: 12.5, weight: .semibold, design: .monospaced)
    public static let bodySmall = Font.system(size: 11.5, weight: .regular, design: .monospaced)
    public static let caption = Font.system(size: 11, weight: .regular, design: .monospaced)
    public static let captionBold = Font.system(size: 11, weight: .semibold, design: .monospaced)
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}
