import SwiftUI

/// Shared State-of-Charge progress bar with:
/// - Floored SoC fill
/// - Cold-battery icy-blue segment when cold-soaked with unavailable range >= 1 km
/// - Dual-tone charge-limit tick ONLY when limit is strictly < 100% (>= 50 && < 100)
public struct SocProgressBar: View {
    public let socPercent: Int
    public let chargeLimitPercent: Int?
    public let isCharging: Bool
    public let isColdBattery: Bool
    public let coldUnavailablePercent: Double
    public var height: CGFloat = 8

    public init(
        socPercent: Int,
        chargeLimitPercent: Int?,
        isCharging: Bool,
        isColdBattery: Bool,
        coldUnavailablePercent: Double = 0,
        height: CGFloat = 8
    ) {
        self.socPercent = socPercent
        self.chargeLimitPercent = chargeLimitPercent
        self.isCharging = isCharging
        self.isColdBattery = isColdBattery
        self.coldUnavailablePercent = coldUnavailablePercent
        self.height = height
    }

    public var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let clampedSoc = CGFloat(max(0, min(100, socPercent)))
            let fillWidth = max(clampedSoc > 0 ? 4 : 0, (clampedSoc / 100.0) * width)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LucidTheme.socBarTrack)
                    .frame(height: max(4, height - 2))

                // Main SoC fill
                Capsule()
                    .fill(isCharging ? LucidTheme.socBarCharging : LucidTheme.socBarNormal)
                    .frame(width: fillWidth, height: max(4, height - 2))

                // Icy-blue cold-locked cap on the right tip of the fill bar
                if isColdBattery, coldUnavailablePercent > 0, fillWidth > 8 {
                    let coldWidth = max(4, min(fillWidth * 0.45, CGFloat(coldUnavailablePercent / 100.0) * width))
                    Capsule()
                        .fill(LucidTheme.socBarColdSegment)
                        .frame(width: coldWidth, height: max(4, height - 2))
                        .offset(x: max(0, fillWidth - coldWidth))
                }

                // Dual-tone charge-limit tick ONLY when limit < 100%
                if let limit = chargeLimitPercent, limit >= 50, limit < 100 {
                    let tickX = max(2, min(width - 3, (CGFloat(limit) / 100.0) * width))
                    ZStack {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.black.opacity(0.65))
                            .frame(width: 3, height: height + 2)
                        RoundedRectangle(cornerRadius: 0.75)
                            .fill(Color.white.opacity(0.92))
                            .frame(width: 1.5, height: height)
                    }
                    .offset(x: tickX - 1.5)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: height + 2)
        .animation(.smooth(duration: 0.35), value: socPercent)
        .animation(.smooth(duration: 0.35), value: isCharging)
        .animation(.smooth(duration: 0.35), value: chargeLimitPercent)
    }
}
