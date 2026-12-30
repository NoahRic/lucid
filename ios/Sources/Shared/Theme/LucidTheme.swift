import SwiftUI
import UIKit

public enum LucidTheme {
    private static func adaptive(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            let alpha = traits.userInterfaceStyle == .dark ? darkAlpha : lightAlpha
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return UIColor(red: r, green: g, blue: b, alpha: alpha)
        })
    }

    // Backgrounds
    public static let backgroundDeep = adaptive(light: 0xF4F4F1, dark: 0x0B0D10)
    public static let surface = adaptive(light: 0xFFFFFF, dark: 0x12151B)
    public static let surfaceElevated = adaptive(light: 0xF7F6F2, dark: 0x181C24)
    public static let surfaceSubtle = adaptive(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.045, darkAlpha: 0.055)
    public static let borderHairline = adaptive(light: 0x0F172A, dark: 0xF4F2EE, lightAlpha: 0.09, darkAlpha: 0.09)
    public static let borderStrong = adaptive(light: 0x0F172A, dark: 0xF4F2EE, lightAlpha: 0.16, darkAlpha: 0.18)

    // Widget Gradients (matches Scriptable widget light/dark aesthetic)
    public static let widgetGradientTop = adaptive(light: 0xF8F9FB, dark: 0x343B48)
    public static let widgetGradientBottom = adaptive(light: 0xEEF0F4, dark: 0x222731)

    // Text Inks
    public static let inkPrimary = adaptive(light: 0x14171F, dark: 0xF4F2EE)
    public static let inkSecondary = adaptive(light: 0x515A6B, dark: 0xA2A8B4)
    public static let inkMuted = adaptive(light: 0x768092, dark: 0x707785)

    // Brand & Semantic Accents
    public static let gold = adaptive(light: 0x9A7438, dark: 0xD9BC8C)
    public static let goldBright = adaptive(light: 0x7D5B24, dark: 0xEBD3A8)
    public static let primaryButtonInk = adaptive(light: 0xFFFFFF, dark: 0x14120E)
    public static let goldSoft = adaptive(light: 0x9A7438, dark: 0xD9BC8C, lightAlpha: 0.14, darkAlpha: 0.16)
    public static let goldBorder = adaptive(light: 0x9A7438, dark: 0xD9BC8C, lightAlpha: 0.42, darkAlpha: 0.45)

    public static let sage = adaptive(light: 0x15803D, dark: 0x63C497)
    public static let sageSoft = adaptive(light: 0x15803D, dark: 0x63C497, lightAlpha: 0.13, darkAlpha: 0.16)

    public static let amber = adaptive(light: 0xB45309, dark: 0xE6A85C)
    public static let amberSoft = adaptive(light: 0xB45309, dark: 0xE6A85C, lightAlpha: 0.13, darkAlpha: 0.18)

    public static let heat = adaptive(light: 0xC2410C, dark: 0xFB923C)
    public static let heatSoft = adaptive(light: 0xEA580C, dark: 0xFB923C, lightAlpha: 0.15, darkAlpha: 0.24)
    public static let heatBorder = adaptive(light: 0xEA580C, dark: 0xFB923C, lightAlpha: 0.45, darkAlpha: 0.62)

    public static let cool = adaptive(light: 0x0284C7, dark: 0x7DD3FC)
    public static let coolSoft = adaptive(light: 0x0284C7, dark: 0x38BDF8, lightAlpha: 0.15, darkAlpha: 0.24)
    public static let coolBorder = adaptive(light: 0x0284C7, dark: 0x7DD3FC, lightAlpha: 0.45, darkAlpha: 0.62)

    public static let coral = adaptive(light: 0xDC2626, dark: 0xE06C6C)
    public static let coralSoft = adaptive(light: 0xDC2626, dark: 0xE06C6C, lightAlpha: 0.12, darkAlpha: 0.18)

    public static let socBarTrack = adaptive(light: 0x0F172A, dark: 0xFFFFFF, lightAlpha: 0.11, darkAlpha: 0.14)
    public static let socBarCharging = adaptive(light: 0x16A34A, dark: 0x2FB37C)
    public static let socBarNormal = adaptive(light: 0xB88D44, dark: 0xCFA45C)
    public static let socBarColdSegment = adaptive(light: 0x0284C7, dark: 0x38BDF8)

    public static func climateTint(for direction: ClimateDirection) -> Color {
        switch direction {
        case .heating: return heat
        case .cooling: return cool
        case .on: return goldBright
        }
    }

    public static func climateSoftFill(for direction: ClimateDirection) -> Color {
        switch direction {
        case .heating: return heatSoft
        case .cooling: return coolSoft
        case .on: return goldSoft
        }
    }

    public static func climateBorderColor(for direction: ClimateDirection) -> Color {
        switch direction {
        case .heating: return heatBorder
        case .cooling: return coolBorder
        case .on: return goldBorder
        }
    }
}

public struct LucidCardModifier: ViewModifier {
    public var padding: CGFloat = 16
    public var cornerRadius: CGFloat = 20

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(LucidTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(LucidTheme.borderHairline, lineWidth: 1)
            )
    }
}

public extension View {
    func lucidCard(padding: CGFloat = 16, cornerRadius: CGFloat = 20) -> some View {
        modifier(LucidCardModifier(padding: padding, cornerRadius: cornerRadius))
    }
}
