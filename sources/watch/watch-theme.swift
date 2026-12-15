import SwiftUI

/// Colors of the approved ZeroTap watch design: white digits on black, one lime accent.
enum WatchTheme {
    static let accent = Color(red: 0.78, green: 0.96, blue: 0.24)
    static let accentFill = accent.opacity(0.22)
    static let surface = Color(white: 0.13)
    static let control = Color(white: 0.22)
    static let secondaryText = Color(white: 0.64)
    static let disabledText = Color(white: 0.42)
    static let cardRadius: CGFloat = 16
    /// Minimum hit area for watch controls, even when the glyph is drawn smaller.
    static let minimumTarget: CGFloat = 44
    /// Painted size of compact actions; their hit area stays `minimumTarget`.
    static let compactControl: CGFloat = 32
}

/// Spacing tokens from the shared scale (2, 4, 8, 12, 16, 24, 32 pt).
enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let base: CGFloat = 16
    static let lg: CGFloat = 24
}
