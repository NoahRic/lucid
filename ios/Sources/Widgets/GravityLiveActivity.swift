import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct GravityLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GravityActivityAttributes.self) { context in
            // Lock Screen / Notification Center Banner
            GravityLiveActivityBannerView(context: context)
                .activityBackgroundTint(LucidTheme.surface)
                .activitySystemActionForegroundColor(LucidTheme.goldBright)
        } dynamicIsland: { context in
            DynamicIsland {
                // Expanded Dynamic Island
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        if isChargingMode(context.state.mode) {
                            SocProgressRing(
                                socPercent: context.state.socPercent,
                                symbol: "bolt.fill",
                                accent: LucidTheme.sage,
                                size: 28
                            )
                        } else if context.state.mode == .preconditioning {
                            SuvClimateGlyph(
                                accent: primaryAccent(for: context.state),
                                size: 22
                            )
                            .frame(width: 32, height: 28)
                        } else {
                            Image(systemName: leadingSymbol(for: context.state))
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(primaryAccent(for: context.state))
                                .frame(width: 30, height: 28)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(expandedLeadingTitle(for: context.state))
                                .font(.headline.weight(.bold).monospacedDigit())
                                .foregroundStyle(primaryAccent(for: context.state))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(expandedLeadingSubtitle(for: context.state))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .padding(.leading, 4)
                    .padding(.top, 2)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.mode == .keylessDrive, let deadline = context.state.keylessDriveDeadline {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(timerInterval: context.state.updatedAt...deadline, countsDown: true)
                                .font(.headline.weight(.bold).monospacedDigit())
                                .foregroundStyle(LucidTheme.goldBright)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 68, alignment: .trailing)
                            Text("Remaining")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.trailing, 4)
                        .padding(.top, 2)
                    } else if context.state.mode == .preconditioning {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(context.state.targetTempLabel)
                                .font(.headline.weight(.bold).monospacedDigit())
                                .foregroundStyle(LucidTheme.climateTint(for: context.state.climateDirection))
                                .lineLimit(1)
                                .contentTransition(.numericText())
                            Text("\(context.state.socPercent)% battery")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.trailing, 4)
                        .padding(.top, 2)
                    } else {
                        VStack(alignment: .trailing, spacing: 2) {
                            HStack(spacing: 3) {
                                Text("\(context.state.socPercent)%")
                                    .font(.headline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .contentTransition(.numericText())
                                if context.state.isColdBattery {
                                    Image(systemName: "snowflake")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(LucidTheme.cool)
                                }
                            }
                            if let limit = context.state.chargeLimitPercent {
                                Text("Limit \(limit)%")
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.trailing, 4)
                        .padding(.top, 2)
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        HStack(alignment: .center, spacing: 10) {
                            Image(context.attributes.cutoutAssetName)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 76, height: 42)

                            VStack(alignment: .leading, spacing: 5) {
                                if context.state.mode == .keylessDrive {
                                    Text("Ready to Drive")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(LucidTheme.goldBright)
                                    Text("Shift into Drive before timer expires")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                } else if context.state.mode == .preconditioning {
                                    HStack(spacing: 4) {
                                        if context.state.climateDirection == .on {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(LucidTheme.sage)
                                            Text("At \(context.state.targetTempLabel)")
                                                .font(.subheadline.weight(.bold).monospacedDigit())
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                        } else {
                                            Text("Cabin \(context.state.interiorTempLabel)")
                                                .font(.subheadline.weight(.bold).monospacedDigit())
                                                .lineLimit(1)
                                                .contentTransition(.numericText())
                                            Image(systemName: "arrow.right")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.secondary)
                                            Text(context.state.targetTempLabel)
                                                .font(.subheadline.weight(.bold).monospacedDigit())
                                                .foregroundStyle(LucidTheme.climateTint(for: context.state.climateDirection))
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Text("Outside \(context.state.exteriorTempLabel)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                    }
                                    SocProgressBar(
                                        socPercent: context.state.socPercent,
                                        chargeLimitPercent: context.state.chargeLimitPercent,
                                        isCharging: false,
                                        isColdBattery: context.state.isColdBattery,
                                        coldUnavailablePercent: context.state.coldUnavailablePercent,
                                        height: 5
                                    )
                                } else {
                                    HStack(alignment: .center, spacing: 6) {
                                        Text("\(context.state.estimatedRangeValue) \(context.state.distanceUnit)")
                                            .font(.subheadline.weight(.bold).monospacedDigit())
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                            .contentTransition(.numericText())

                                        Spacer(minLength: 4)

                                        secondaryDetail(for: context.state)
                                    }

                                    SocProgressBar(
                                        socPercent: context.state.socPercent,
                                        chargeLimitPercent: context.state.chargeLimitPercent,
                                        isCharging: true,
                                        isColdBattery: context.state.isColdBattery,
                                        coldUnavailablePercent: context.state.coldUnavailablePercent,
                                        height: 6
                                    )

                                    HStack(spacing: 6) {
                                        Text(context.attributes.vehicleName)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if let added = context.state.sessionAddedLabel {
                                            Text("· \(added)")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        if context.state.mode == .chargingAndPreconditioning {
                                            Text("· \(context.state.interiorTempLabel)→\(context.state.targetTempLabel)")
                                                .font(.caption2.weight(.semibold).monospacedDigit())
                                                .foregroundStyle(LucidTheme.climateTint(for: context.state.climateDirection))
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        if let finish = context.state.estimatedFinishDate, finish > Date() {
                                            Text("Done \(finish, style: .time)")
                                                .font(.caption2.weight(.medium).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }

                        if context.state.mode == .keylessDrive {
                            Button(intent: ToggleKeylessDriveIntent()) {
                                Label("Cancel Keyless Drive", systemImage: "xmark")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(LucidTheme.coralSoft)
                                    .foregroundStyle(LucidTheme.coral)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        } else if context.state.mode != .charging {
                            HStack(spacing: 8) {
                                Button(intent: StopClimateIntent()) {
                                    Label("Stop Climate", systemImage: "power")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(LucidTheme.coralSoft)
                                        .foregroundStyle(LucidTheme.coral)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button(intent: RefreshVehicleIntent()) {
                                    Label("Refresh", systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(LucidTheme.surfaceSubtle)
                                        .foregroundStyle(.primary)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                if isChargingMode(context.state.mode) {
                    SocNumberRing(
                        socPercent: context.state.socPercent,
                        accent: LucidTheme.sage,
                        size: 22
                    )
                } else if context.state.mode == .preconditioning {
                    SuvClimateGlyph(
                        accent: primaryAccent(for: context.state),
                        size: 18
                    )
                    .frame(height: 22, alignment: .center)
                    .padding(.leading, 2)
                } else {
                    Image(systemName: leadingSymbol(for: context.state))
                        .foregroundStyle(primaryAccent(for: context.state))
                        .font(.system(size: 16, weight: .semibold))
                        .frame(height: 22, alignment: .center)
                        .padding(.leading, 2)
                }
            } compactTrailing: {
                if context.state.mode == .keylessDrive, let deadline = context.state.keylessDriveDeadline {
                    Text(timerInterval: context.state.updatedAt...deadline, countsDown: true)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(LucidTheme.goldBright)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 44, alignment: .trailing)
                        .frame(height: 22, alignment: .center)
                        .padding(.trailing, 2)
                } else if context.state.mode == .preconditioning {
                    let dir = context.state.climateDirection
                    let tint = LucidTheme.climateTint(for: dir)
                    let cur = shortTemp(context.state.interiorTempLabel)
                    let tgt = shortTemp(context.state.targetTempLabel)
                    ViewThatFits(in: .horizontal) {
                        if dir == .on {
                            HStack(spacing: 2.5) {
                                Text(tgt)
                                    .foregroundStyle(.white)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(LucidTheme.sage)
                            }
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .lineLimit(1)
                            .contentTransition(.numericText())
                        } else if cur != tgt {
                            HStack(spacing: 1.5) {
                                Text(cur)
                                    .foregroundStyle(.white)
                                Text("→")
                                    .foregroundStyle(tint.opacity(0.85))
                                Text(tgt)
                                    .foregroundStyle(tint)
                            }
                            .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                            .lineLimit(1)
                            .contentTransition(.numericText())
                        }
                        Text(dir == .on ? tgt : cur)
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(dir == .on ? LucidTheme.sage : tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .contentTransition(.numericText())
                    }
                    .frame(height: 22, alignment: .center)
                    .padding(.trailing, 2)
                } else if let remaining = compactRemainingLabel(until: context.state.estimatedFinishDate) {
                    let medium = mediumRemainingLabel(until: context.state.estimatedFinishDate) ?? remaining
                    let short = shortRemainingLabel(until: context.state.estimatedFinishDate) ?? remaining
                    ViewThatFits(in: .horizontal) {
                        Text(remaining)
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(LucidTheme.sage)
                            .lineLimit(1)

                        Text(medium)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(LucidTheme.sage)
                            .lineLimit(1)

                        Text(short)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(LucidTheme.sage)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(height: 22, alignment: .center)
                    .padding(.trailing, 2)
                } else {
                    Text(String(format: "%.0fkW", context.state.chargeRateKw))
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(LucidTheme.sage)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(height: 22, alignment: .center)
                        .padding(.trailing, 2)
                }
            } minimal: {
                if isChargingMode(context.state.mode) {
                    SocNumberRing(
                        socPercent: context.state.socPercent,
                        accent: LucidTheme.sage,
                        size: 22
                    )
                } else if context.state.mode == .preconditioning {
                    Image(systemName: minimalClimateSymbol(for: context.state.climateDirection))
                        .foregroundStyle(primaryAccent(for: context.state))
                        .font(.system(size: 13, weight: .bold))
                } else {
                    Image(systemName: leadingSymbol(for: context.state))
                        .foregroundStyle(primaryAccent(for: context.state))
                        .font(.system(size: 12.5, weight: .bold))
                }
            }
            .widgetURL(URL(string: isChargingMode(context.state.mode) ? "lucidgravity://charging" : "lucidgravity://climate"))
        }
    }

    private func shortTemp(_ label: String) -> String {
        label.replacingOccurrences(of: "F", with: "").replacingOccurrences(of: "C", with: "")
    }

    private func compactRemainingLabel(until finishDate: Date?) -> String? {
        guard let finishDate else { return nil }
        let mins = Int(ceil(finishDate.timeIntervalSinceNow / 60.0))
        guard mins > 0 else { return nil }
        let h = mins / 60
        let m = mins % 60
        if h > 0 {
            return m > 0 ? "\(h)h\(m)m" : "\(h)h"
        }
        return "\(m)m"
    }

    private func mediumRemainingLabel(until finishDate: Date?) -> String? {
        guard let finishDate else { return nil }
        let mins = Int(ceil(finishDate.timeIntervalSinceNow / 60.0))
        guard mins > 0 else { return nil }
        if mins >= 60 {
            let tenths = (Double(mins) / 6.0).rounded() / 10.0
            if tenths.truncatingRemainder(dividingBy: 1) == 0 {
                return "\(Int(tenths))h"
            }
            return String(format: "%.1fh", tenths)
        }
        return "\(mins)m"
    }

    private func shortRemainingLabel(until finishDate: Date?) -> String? {
        guard let finishDate else { return nil }
        let mins = Int(ceil(finishDate.timeIntervalSinceNow / 60.0))
        guard mins > 0 else { return nil }
        if mins >= 60 {
            return "\(max(1, Int((Double(mins) / 60.0).rounded())))h"
        }
        return "\(mins)m"
    }

    private func expandedLeadingTitle(for state: GravityActivityAttributes.ContentState) -> String {
        switch state.mode {
        case .charging, .chargingAndPreconditioning:
            return state.chargeRateKw > 0 ? String(format: "%.1f kW", state.chargeRateKw) : "Charging"
        case .chargeComplete:
            return "Charge Complete"
        case .preconditioning:
            return state.climateDirection == .on ? "At Target" : state.climateDirection.displayWord
        case .keylessDrive:
            return "Keyless Drive"
        }
    }

    private func expandedLeadingSubtitle(for state: GravityActivityAttributes.ContentState) -> String {
        switch state.mode {
        case .charging:
            return state.chargeRateSpeedLabel
        case .chargeComplete:
            if let limit = state.chargeLimitPercent {
                return "Reached \(limit)% limit"
            }
            return "Ready to unplug"
        case .chargingAndPreconditioning:
            return state.climateDirection == .on ? "Climate On" : state.climateDirection.displayWord
        case .preconditioning:
            return "Cabin \(state.interiorTempLabel)"
        case .keylessDrive:
            return "No key needed"
        }
    }

    private func isChargingMode(_ mode: GravityActivityMode) -> Bool {
        mode == .charging || mode == .chargingAndPreconditioning
    }

    private func leadingSymbol(for state: GravityActivityAttributes.ContentState) -> String {
        switch state.mode {
        case .charging, .chargingAndPreconditioning:
            return "bolt.fill"
        case .chargeComplete:
            return "checkmark.circle.fill"
        case .preconditioning:
            return "fan.fill"
        case .keylessDrive:
            return "key.suv.side.fill"
        }
    }

    private func minimalClimateSymbol(for direction: ClimateDirection) -> String {
        switch direction {
        case .heating: return "heat.waves.and.fan"
        case .cooling: return "snowflake"
        case .on: return "fan.fill"
        }
    }

    private func primaryAccent(for state: GravityActivityAttributes.ContentState) -> Color {
        switch state.mode {
        case .charging, .chargeComplete:
            return LucidTheme.sage
        case .preconditioning, .chargingAndPreconditioning:
            return LucidTheme.climateTint(for: state.climateDirection)
        case .keylessDrive:
            return LucidTheme.goldBright
        }
    }

    @ViewBuilder
    private func secondaryDetail(for state: GravityActivityAttributes.ContentState) -> some View {
        if isChargingMode(state.mode), let remaining = compactRemainingLabel(until: state.estimatedFinishDate) {
            HStack(spacing: 4) {
                Image(systemName: "clock")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(remaining) left")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(LucidTheme.sage)
                    .lineLimit(1)
            }
        } else {
            Text("\(state.interiorTempLabel) → \(state.targetTempLabel)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LucidTheme.climateTint(for: state.climateDirection))
                .lineLimit(1)
        }
    }
}

private struct SuvClimateGlyph: View {
    let accent: Color
    let size: CGFloat

    var body: some View {
        let fanSize = size * 0.45
        ZStack {
            Image(systemName: "suv.side.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(accent)

            Image(systemName: "fan.fill")
                .font(.system(size: fanSize, weight: .bold))
                .blendMode(.destinationOut)
                .offset(x: size * 0.06, y: -size * 0.06)
        }
        .compositingGroup()
    }
}

private struct SocNumberRing: View {
    let socPercent: Int
    let accent: Color
    let size: CGFloat

    private var progress: CGFloat {
        min(1, max(0, CGFloat(socPercent) / 100.0))
    }

    var body: some View {
        let stroke = max(2.0, size * 0.10)
        ZStack {
            Circle()
                .inset(by: stroke / 2)
                .stroke(accent.opacity(0.28), lineWidth: stroke)
            Circle()
                .inset(by: stroke / 2)
                .trim(from: 0, to: progress)
                .stroke(accent, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(socPercent)")
                .font(.system(size: socPercent >= 100 ? size * 0.34 : size * 0.42, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText())
        }
        .frame(width: size, height: size)
    }
}

private struct SocProgressRing: View {
    let socPercent: Int
    let symbol: String
    let accent: Color
    let size: CGFloat

    private var progress: CGFloat {
        min(1, max(0, CGFloat(socPercent) / 100.0))
    }

    var body: some View {
        let stroke = max(2.0, size * 0.11)
        ZStack {
            Circle()
                .inset(by: stroke / 2)
                .stroke(accent.opacity(0.26), lineWidth: stroke)
            Circle()
                .inset(by: stroke / 2)
                .trim(from: 0, to: progress)
                .stroke(accent, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: symbol)
                .font(.system(size: size * 0.40, weight: .bold))
                .foregroundStyle(accent)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Lock Screen Live Activity Banner

private struct GravityLiveActivityBannerView: View {
    let context: ActivityViewContext<GravityActivityAttributes>

    private var state: GravityActivityAttributes.ContentState { context.state }
    private var isCharging: Bool { state.mode == .charging || state.mode == .chargingAndPreconditioning }
    private var isComplete: Bool { state.mode == .chargeComplete }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(context.attributes.vehicleName.uppercased())
                            .font(.caption2.weight(.bold))
                            .tracking(1.1)
                            .foregroundStyle(LucidTheme.goldBright)
                        if isCharging {
                            Label(String(format: "%.1f kW", state.chargeRateKw), systemImage: "bolt.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LucidTheme.sage)
                        } else if isComplete {
                            Label("Complete", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LucidTheme.sage)
                        }
                        if state.mode == .keylessDrive {
                            Label("Keyless Drive", systemImage: "key.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(LucidTheme.goldBright)
                        } else if state.mode != .charging && !isComplete {
                            let dir = state.climateDirection
                            Label(
                                dir == .on ? "Climate On" : dir.displayWord,
                                systemImage: dir.symbolName
                            )
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(LucidTheme.climateTint(for: dir))
                        }
                    }

                    if state.mode == .keylessDrive, let deadline = state.keylessDriveDeadline {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(timerInterval: state.updatedAt...deadline, countsDown: true)
                                .font(.title2.weight(.bold).monospacedDigit())
                                .foregroundStyle(LucidTheme.goldBright)
                            Text("left to drive")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(LucidTheme.inkSecondary)
                        }
                    } else if state.mode == .preconditioning {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(state.interiorTempLabel)
                                .font(.title2.weight(.bold).monospacedDigit())
                                .foregroundStyle(LucidTheme.inkPrimary)
                                .contentTransition(.numericText())
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LucidTheme.inkMuted)
                            Text(state.targetTempLabel)
                                .font(.title2.weight(.bold).monospacedDigit())
                                .foregroundStyle(LucidTheme.climateTint(for: state.climateDirection))
                                .contentTransition(.numericText())
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(state.estimatedRangeValue) \(state.distanceUnit)")
                                .font(.title2.weight(.bold).monospacedDigit())
                                .foregroundStyle(LucidTheme.inkPrimary)
                                .contentTransition(.numericText())

                            HStack(spacing: 3) {
                                Text("\(state.socPercent)%")
                                    .font(.headline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(LucidTheme.sage)
                                    .contentTransition(.numericText())
                                if state.isColdBattery {
                                    Image(systemName: "snowflake")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(LucidTheme.cool)
                                }
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                Image(context.attributes.cutoutAssetName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 92, height: 50)
            }

            if isCharging || isComplete {
                SocProgressBar(
                    socPercent: state.socPercent,
                    chargeLimitPercent: state.chargeLimitPercent,
                    isCharging: isCharging,
                    isColdBattery: state.isColdBattery,
                    coldUnavailablePercent: state.coldUnavailablePercent,
                    height: 7
                )
            }

            HStack {
                if isComplete {
                    HStack(spacing: 6) {
                        Text(state.chargeLimitPercent.map { "Reached \($0)% limit" } ?? "Charging complete")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LucidTheme.sage)
                        if let added = state.sessionAddedLabel {
                            Text("· \(added)")
                                .font(.caption)
                                .foregroundStyle(LucidTheme.inkMuted)
                        }
                    }
                    Spacer()
                    Text(state.updatedAt, style: .time)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(LucidTheme.inkMuted)
                } else if isCharging {
                    HStack(spacing: 6) {
                        Text(state.chargeRateSpeedLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LucidTheme.inkSecondary)
                        if let added = state.sessionAddedLabel {
                            Text("· \(added)")
                                .font(.caption)
                                .foregroundStyle(LucidTheme.inkMuted)
                        }
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        if let finish = state.estimatedFinishDate {
                            HStack(spacing: 3) {
                                Image(systemName: "clock")
                                    .font(.caption2)
                                Text(finish, style: .timer)
                                    .monospacedDigit()
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LucidTheme.sage)
                        }
                        Button(intent: RefreshVehicleIntent()) {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(state.updatedAt, style: .time)
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(LucidTheme.surfaceSubtle)
                            .foregroundStyle(LucidTheme.inkSecondary)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                } else if state.mode == .keylessDrive {
                    Text("Shift into Drive without a keyfob")
                        .font(.caption)
                        .foregroundStyle(LucidTheme.inkSecondary)
                    Spacer()
                    Button(intent: ToggleKeylessDriveIntent()) {
                        Label("Cancel", systemImage: "xmark")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(LucidTheme.coralSoft)
                            .foregroundStyle(LucidTheme.coral)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 6) {
                        Text("Outside \(state.exteriorTempLabel)")
                            .font(.caption)
                            .foregroundStyle(LucidTheme.inkSecondary)
                        Text("· \(state.socPercent)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(LucidTheme.inkMuted)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Button(intent: RefreshVehicleIntent()) {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2.weight(.bold))
                                .padding(5)
                                .background(LucidTheme.surfaceSubtle)
                                .foregroundStyle(LucidTheme.inkSecondary)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        Button(intent: StopClimateIntent()) {
                            Label("Stop", systemImage: "power")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(LucidTheme.coralSoft)
                                .foregroundStyle(LucidTheme.coral)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
    }
}
