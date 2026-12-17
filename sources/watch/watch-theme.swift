import SwiftUI

/// Colors of the approved ZeroTap watch design: white digits on black, one lime accent.
enum WatchTheme {
    static let accent = Color(red: 200 / 255, green: 250 / 255, blue: 69 / 255)
    static let accentFill = accent.opacity(0.18)
    static let advanceAlertFill = accent.opacity(0.12)
    static let surface = Color(white: 0.13)
    static let control = Color(white: 0.22)
    static let secondaryText = Color(white: 0.64)
    static let cardRadius: CGFloat = 16
    /// Minimum hit area for watch controls, even when the glyph is drawn smaller.
    static let minimumTarget: CGFloat = 44
    /// Painted size of compact actions; their hit area stays `minimumTarget`.
    static let compactControl: CGFloat = 32
    /// Outer radius of the foreground pre-alert treatment at watch scale.
    static let screenCornerRadius: CGFloat = 34
}

/// Spacing tokens from the shared scale (2, 4, 8, 12, 16, 24, 32 pt).
enum Spacing {
    static let xxs: CGFloat = 2
    static let xsmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let base: CGFloat = 16
    static let large: CGFloat = 24
}
