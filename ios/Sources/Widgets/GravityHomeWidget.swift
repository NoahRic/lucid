import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry & Provider

struct GravityWidgetEntry: TimelineEntry {
    let date: Date
    let vehicle: LucidVehicle?
    let prefs: LucidPreferences
    let trustedClosures: TrustedClosures?
    let updatedAt: Date?
    let isStale: Bool
    let pendingCommand: String?
    let keylessDriveDeadline: Date?
}

struct GravityTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> GravityWidgetEntry {
        let demo = LucidVehicle.demo(.normal)
        return GravityWidgetEntry(
            date: Date(),
            vehicle: demo,
            prefs: .default,
            trustedClosures: TrustedClosures(
                chargePort: "CLOSED",
                frontCargo: "CLOSED",
                rearCargo: "CLOSED",
                chargePortReliable: true,
                cargoReliable: true
            ),
            updatedAt: Date(),
            isStale: false,
            pendingCommand: nil,
            keylessDriveDeadline: nil
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (GravityWidgetEntry) -> Void) {
        let store = SharedStore.shared
        let prefs = store.loadPreferences()
        if let v = store.currentVehicle() {
            completion(GravityWidgetEntry(
                date: Date(),
                vehicle: v,
                prefs: prefs,
                trustedClosures: store.resolveTrustedClosures(for: v),
                updatedAt: store.lastUpdatedDate,
                isStale: false,
                pendingCommand: store.pendingCommand,
                keylessDriveDeadline: store.keylessDriveDeadline
            ))
        } else {
            completion(placeholder(in: context))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GravityWidgetEntry>) -> Void) {
        Task {
            let store = SharedStore.shared
            let prefs = store.loadPreferences()
            var isStale = false
            let pending = store.pendingCommand

            // Skip network fetch while an inline AppIntent is pending or for 15s right after it finishes
            let justActed = pending != nil || (store.lastActionDate.map { Date().timeIntervalSince($0) < 15 } ?? false)

            if !store.isDemoMode, !justActed, store.loadSession() != nil {
                let prevVehicle = store.currentVehicle()
                await LucidIntentExecutor.refreshNow()
                if store.currentVehicle() == nil && prevVehicle != nil {
                    isStale = true
                }
            }

            let vehicle = store.currentVehicle()
            let closures = vehicle.map { store.resolveTrustedClosures(for: $0) }
            let now = Date()
            let entry = GravityWidgetEntry(
                date: now,
                vehicle: vehicle,
                prefs: prefs,
                trustedClosures: closures,
                updatedAt: store.lastUpdatedDate ?? now,
                isStale: isStale,
                pendingCommand: store.pendingCommand,
                keylessDriveDeadline: store.keylessDriveDeadline
            )

            // Refresh cadence: 20s after an inline action, 1 min while climate/charging is active, 10 min otherwise
            let isActive = vehicle.map { VehicleTelemetryRules.isClimateActive($0) || VehicleTelemetryRules.isCharging($0) } ?? false
            let refreshInterval: TimeInterval = justActed ? 20 : (isActive ? 60 : 600)
            let nextRefresh = now.addingTimeInterval(refreshInterval)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }
}

// MARK: - Widget Configuration

struct GravityHomeWidget: Widget {
    static let kind = "GravityHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: GravityTimelineProvider()) { entry in
            GravityHomeWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [LucidTheme.widgetGradientTop, LucidTheme.widgetGradientBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        }
        .configurationDisplayName("Lucid Gravity")
        .description("Live range, floored battery %, cold indicator, and inline Lock, Climate, Keyless, and Refresh controls.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .systemLarge,
            .accessoryRectangular,
            .accessoryCircular,
            .accessoryInline,
        ])
        .excludingCarPlayWidget()
    }
}

private extension WidgetConfiguration {
    func excludingCarPlayWidget() -> some WidgetConfiguration {
        if #available(iOS 26.0, *) {
            return self.disfavoredLocations([.carPlay], for: [.systemSmall, .systemMedium, .systemLarge])
        } else {
            return self
        }
    }
}

// MARK: - Widget View

struct GravityHomeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GravityWidgetEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            accessoryCircularView
        case .accessoryRectangular:
            accessoryRectangularView
        case .accessoryInline:
            accessoryInlineView
        case .systemSmall:
            smallWidgetView
        case .systemLarge:
            largeWidgetView
        default:
            mediumWidgetView
        }
    }

    // MARK: Empty State

    private var signedOutView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("GRAVITY")
                .font(.caption.weight(.bold))
                .tracking(1.4)
                .foregroundStyle(LucidTheme.goldBright)
            Text("Open Gravity to sign in or start Preview Mode.")
                .font(.caption)
                .foregroundStyle(LucidTheme.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(URL(string: "lucidgravity://overview"))
    }

    // MARK: Small Home Screen Widget

    @ViewBuilder
    private var smallWidgetView: some View {
        if let v = entry.vehicle {
            let unit = entry.prefs.unit
            let soc = VehicleTelemetryRules.flooredSoC(v)
            let isCold = VehicleTelemetryRules.isColdBattery(v)
            let charging = VehicleTelemetryRules.isCharging(v)
            let limitTick = VehicleTelemetryRules.visibleChargeLimitPercent(v)
            let rangeStr = VehicleTelemetryRules.formattedDistance(km: VehicleTelemetryRules.primaryRangeKm(v), unit: unit)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text((v.config.nickname ?? "GRAVITY").uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(LucidTheme.goldBright)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    refreshPill(compact: true)
                }

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(rangeStr)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(LucidTheme.inkPrimary)
                        .contentTransition(.numericText())
                    Text(unit.rawValue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LucidTheme.inkSecondary)
                }

                HStack(spacing: 4) {
                    Text(soc.map { "\($0)%" } ?? "--%")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(charging ? LucidTheme.sage : LucidTheme.goldBright)
                        .contentTransition(.numericText())
                    if isCold {
                        Image(systemName: "snowflake")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(LucidTheme.cool)
                    }
                    Spacer()
                }

                SocProgressBar(
                    socPercent: soc ?? 0,
                    chargeLimitPercent: limitTick,
                    isCharging: charging,
                    isColdBattery: isCold,
                    coldUnavailablePercent: VehicleTelemetryRules.coldUnavailableBarPercent(v),
                    height: 6
                )

                Spacer(minLength: 2)
                dynamicStatusLine(vehicle: v)
            }
            .widgetURL(URL(string: "lucidgravity://overview"))
        } else {
            signedOutView
        }
    }

    // MARK: Medium Home Screen Widget (Telemetry + Cutout + Inline AppIntent Buttons)

    @ViewBuilder
    private var mediumWidgetView: some View {
        if let v = entry.vehicle {
            let unit = entry.prefs.unit
            let soc = VehicleTelemetryRules.flooredSoC(v)
            let isCold = VehicleTelemetryRules.isColdBattery(v)
            let charging = VehicleTelemetryRules.isCharging(v)
            let limitTick = VehicleTelemetryRules.visibleChargeLimitPercent(v)
            let rangeStr = VehicleTelemetryRules.formattedDistance(km: VehicleTelemetryRules.primaryRangeKm(v), unit: unit)
            let cutout = VehicleTelemetryRules.resolveCutoutAssetName(
                for: v,
                paintOverride: entry.prefs.paintOverride,
                appearanceOverride: entry.prefs.appearanceOverride
            )

            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    // Left: Telemetry Column
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text((v.config.nickname ?? "GRAVITY").uppercased())
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(LucidTheme.goldBright)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            refreshPill(compact: false)

                            if entry.isStale {
                                Image(systemName: "icloud.slash")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(LucidTheme.inkMuted)
                            }
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(rangeStr)
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                .foregroundStyle(LucidTheme.inkPrimary)
                                .contentTransition(.numericText())
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(unit.rawValue)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(LucidTheme.inkSecondary)

                            Spacer(minLength: 4)

                            HStack(spacing: 3) {
                                Text(soc.map { "\($0)%" } ?? "--%")
                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                                    .foregroundStyle(charging ? LucidTheme.sage : LucidTheme.goldBright)
                                    .contentTransition(.numericText())
                                if isCold {
                                    Image(systemName: "snowflake")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(LucidTheme.cool)
                                }
                            }
                        }

                        SocProgressBar(
                            socPercent: soc ?? 0,
                            chargeLimitPercent: limitTick,
                            isCharging: charging,
                            isColdBattery: isCold,
                            coldUnavailablePercent: VehicleTelemetryRules.coldUnavailableBarPercent(v),
                            height: 7
                        )

                        dynamicStatusLine(vehicle: v)
                            .padding(.top, 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Right: Gravity Transparent Cutout PNG
                    Image(cutout)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 128, height: 74)
                        .shadow(color: .black.opacity(0.22), radius: 8, y: 5)
                }

                // Bottom Row: Inline AppIntent Action Buttons (No app launch!)
                inlineActionsRow(vehicle: v)
            }
            .widgetURL(URL(string: "lucidgravity://overview"))
        } else {
            signedOutView
        }
    }

    // MARK: Large Home Screen Widget

    @ViewBuilder
    private var largeWidgetView: some View {
        if let v = entry.vehicle {
            let unit = entry.prefs.unit
            let soc = VehicleTelemetryRules.flooredSoC(v)
            let isCold = VehicleTelemetryRules.isColdBattery(v)
            let charging = VehicleTelemetryRules.isCharging(v)
            let limitTick = VehicleTelemetryRules.visibleChargeLimitPercent(v)
            let rangeStr = VehicleTelemetryRules.formattedDistance(km: VehicleTelemetryRules.primaryRangeKm(v), unit: unit)
            let cutout = VehicleTelemetryRules.resolveCutoutAssetName(
                for: v,
                paintOverride: entry.prefs.paintOverride,
                appearanceOverride: entry.prefs.appearanceOverride
            )
            let closures = entry.trustedClosures ?? TrustedClosures(
                chargePort: "CLOSED", frontCargo: "CLOSED", rearCargo: "CLOSED",
                chargePortReliable: true, cargoReliable: true
            )

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text((v.config.nickname ?? "GRAVITY GT").uppercased())
                            .font(.caption.weight(.bold))
                            .tracking(1.2)
                            .foregroundStyle(LucidTheme.goldBright)
                        Text(VehicleTelemetryRules.formatPowerState(v.system.powerState))
                            .font(.caption2)
                            .foregroundStyle(LucidTheme.inkSecondary)
                    }
                    Spacer()
                    refreshPill(compact: false)
                }

                Image(cutout)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(height: 108)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 7)

                HStack(alignment: .firstTextBaseline) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(rangeStr)
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(LucidTheme.inkPrimary)
                            .contentTransition(.numericText())
                        Text(unit.rawValue)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(LucidTheme.inkSecondary)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        Text(soc.map { "\($0)%" } ?? "--%")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(charging ? LucidTheme.sage : LucidTheme.goldBright)
                            .contentTransition(.numericText())
                        if isCold {
                            Image(systemName: "snowflake")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LucidTheme.cool)
                        }
                    }
                }

                SocProgressBar(
                    socPercent: soc ?? 0,
                    chargeLimitPercent: limitTick,
                    isCharging: charging,
                    isColdBattery: isCold,
                    coldUnavailablePercent: VehicleTelemetryRules.coldUnavailableBarPercent(v),
                    height: 8
                )

                dynamicStatusLine(vehicle: v)

                // Secondary closure telemetry pills (phantom-filtered)
                HStack(spacing: 8) {
                    closureBadge("Frunk", open: closures.isFrunkOpen)
                    closureBadge("Trunk", open: closures.isTrunkOpen)
                    closureBadge("Port", open: closures.isChargePortOpen)
                    Spacer()
                }

                Spacer(minLength: 0)

                inlineActionsRow(vehicle: v)
            }
            .widgetURL(URL(string: "lucidgravity://overview"))
        } else {
            signedOutView
        }
    }

    private func closureBadge(_ title: String, open: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(open ? LucidTheme.amber : LucidTheme.sage)
                .frame(width: 6, height: 6)
            Text("\(title): \(open ? "Open" : "Closed")")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(LucidTheme.inkSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(LucidTheme.surfaceSubtle)
        .clipShape(Capsule())
    }

    // MARK: Lock Screen Accessory Widgets

    @ViewBuilder
    private var accessoryCircularView: some View {
        if let v = entry.vehicle {
            let soc = VehicleTelemetryRules.flooredSoC(v) ?? 0
            let isCold = VehicleTelemetryRules.isColdBattery(v)
            Gauge(value: Double(soc), in: 0...100) {
                Image(systemName: isCold ? "snowflake" : (VehicleTelemetryRules.isCharging(v) ? "bolt.fill" : "car.fill"))
            } currentValueLabel: {
                Text("\(soc)%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
            }
            .gaugeStyle(.accessoryCircular)
        } else {
            Image(systemName: "car.fill")
        }
    }

    @ViewBuilder
    private var accessoryRectangularView: some View {
        if let v = entry.vehicle {
            let unit = entry.prefs.unit
            let soc = VehicleTelemetryRules.flooredSoC(v) ?? 0
            let isCold = VehicleTelemetryRules.isColdBattery(v)
            let rangeStr = VehicleTelemetryRules.formattedDistance(km: VehicleTelemetryRules.primaryRangeKm(v), unit: unit)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: VehicleTelemetryRules.isCharging(v) ? "bolt.fill" : "car.fill")
                    Text(v.config.nickname ?? "Gravity")
                        .font(.caption.weight(.bold))
                    if isCold {
                        Image(systemName: "snowflake")
                    }
                }
                Text("\(rangeStr) \(unit.rawValue) · \(soc)%")
                    .font(.headline.weight(.semibold))
                    .contentTransition(.numericText())
                ProgressView(value: Double(soc), total: 100)
            }
        } else {
            Text("Lucid Gravity")
        }
    }

    @ViewBuilder
    private var accessoryInlineView: some View {
        if let v = entry.vehicle {
            let unit = entry.prefs.unit
            let soc = VehicleTelemetryRules.flooredSoC(v) ?? 0
            let rangeStr = VehicleTelemetryRules.formattedDistance(km: VehicleTelemetryRules.primaryRangeKm(v), unit: unit)
            Label("\(rangeStr) \(unit.rawValue) · \(soc)%", systemImage: VehicleTelemetryRules.isColdBattery(v) ? "snowflake" : "car.fill")
        } else {
            Label("Gravity", systemImage: "car.fill")
        }
    }

    // MARK: Shared Widget Pieces

    private func refreshPill(compact: Bool) -> some View {
        Button(intent: RefreshVehicleIntent()) {
            HStack(spacing: 3) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 9, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                if !compact, let updated = entry.updatedAt {
                    Text(updated, style: .time)
                        .font(.system(size: 9, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(LucidTheme.inkSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(LucidTheme.surfaceSubtle)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(LucidTheme.borderHairline, lineWidth: 0.75)
            )
            .invalidatableContent()
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private func dynamicStatusLine(vehicle v: LucidVehicle) -> some View {
        let unit = entry.prefs.unit
        let charging = VehicleTelemetryRules.isCharging(v)
        let climateOn = VehicleTelemetryRules.isClimateActive(v)
        let locked = VehicleTelemetryRules.isLocked(v)

        if charging {
            HStack(spacing: 3) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                let kw = (v.charging.rateKw ?? 0) > 0 ? String(format: "%.1f kW", v.charging.rateKw ?? 0) : "Charging"
                let mph = (v.charging.rateMph ?? 0) > 0
                    ? "\(Int((unit == .miles ? (v.charging.rateMph ?? 0) : (v.charging.rateMph ?? 0) / VehicleTelemetryRules.kmToMi).rounded())) \(unit.rawValue)/h"
                    : ""
                let prefix = [kw, mph].filter { !$0.isEmpty }.joined(separator: " · ")
                if let mins = v.charging.minutesRemaining, mins > 0 {
                    let eta = Date().addingTimeInterval(mins * 60)
                    Text("\(prefix) · ")
                        .lineLimit(1)
                    Text(eta, style: .timer)
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text(prefix)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(LucidTheme.sage)
            .minimumScaleFactor(0.72)
        } else if climateOn {
            let targetC = VehicleTelemetryRules.resolvedTargetTempC(for: v, preferredTargetC: entry.prefs.targetTempC)
            let dir = VehicleTelemetryRules.climateDirection(for: v, targetTempC: targetC, unit: unit)
            let targetShort = VehicleTelemetryRules.formattedTargetTemp(celsius: targetC, unit: unit, short: true)
            let inShort = VehicleTelemetryRules.formattedTemp(v.cabin.interiorTemp, unit: unit, includeUnit: false)
            let outShort = v.cabin.exteriorTempGlitch == true
                ? "--"
                : VehicleTelemetryRules.formattedTemp(v.cabin.exteriorTemp, unit: unit, includeUnit: false)

            HStack(spacing: 4) {
                Image(systemName: dir.symbolName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                let summary: String = {
                    var parts: [String] = []
                    if !locked { parts.append("Unlocked") }
                    if dir == .on {
                        parts.append("Climate On")
                        if inShort != "--" && outShort != "--" {
                            parts.append("\(inShort) in / \(outShort) out")
                        }
                    } else {
                        let prog = inShort != "--" ? "\(inShort)→\(targetShort)" : targetShort
                        parts.append("\(dir.displayWord) \(prog)")
                        if outShort != "--" { parts.append("\(outShort) out") }
                    }
                    return parts.joined(separator: " · ")
                }()
                Text(summary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(LucidTheme.climateTint(for: dir))
        } else {
            let inShort = VehicleTelemetryRules.formattedTemp(v.cabin.interiorTemp, unit: unit, includeUnit: false)
            let outShort = v.cabin.exteriorTempGlitch == true
                ? "--"
                : VehicleTelemetryRules.formattedTemp(v.cabin.exteriorTemp, unit: unit, includeUnit: false)
            HStack(spacing: 4) {
                Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                let temps = [
                    inShort != "--" ? "\(inShort) in" : nil,
                    outShort != "--" ? "\(outShort) out" : nil,
                ].compactMap { $0 }.joined(separator: " / ")
                let text = [locked ? "Locked" : "Unlocked", temps.isEmpty ? nil : temps]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                Text(text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(locked ? LucidTheme.inkSecondary : LucidTheme.amber)
        }
    }

    private func inlineActionsRow(vehicle v: LucidVehicle) -> some View {
        let locked = VehicleTelemetryRules.isLocked(v)
        let climateOn = VehicleTelemetryRules.isClimateActive(v)
        let targetC = VehicleTelemetryRules.resolvedTargetTempC(for: v, preferredTargetC: entry.prefs.targetTempC)
        let dir = VehicleTelemetryRules.climateDirection(for: v, targetTempC: targetC, unit: entry.prefs.unit)
        let targetShort = VehicleTelemetryRules.formattedTargetTemp(celsius: targetC, unit: entry.prefs.unit, short: true)
        let keylessDeadline = entry.keylessDriveDeadline
        let keylessOn = keylessDeadline != nil || VehicleTelemetryRules.isKeylessActive(v)
        let pending = entry.pendingCommand
        let lockPending = pending == "lock" || pending == "unlock"
        let climatePending = pending == "climate_on" || pending == "climate_off" || pending == "climate_keep"
        let keylessPending = pending == "keyless_driving_on" || pending == "keyless_driving_off"

        let climateLabel: String = {
            if climatePending {
                return pending == "climate_off" ? "Stopping…" : "Starting…"
            }
            guard climateOn else { return "Climate" }
            switch dir {
            case .heating: return "Heat \(targetShort)"
            case .cooling: return "Cool \(targetShort)"
            case .on: return "On · \(targetShort)"
            }
        }()

        return HStack(spacing: 8) {
            widgetActionButton(
                intent: ToggleLockIntent(),
                symbol: lockPending ? "ellipsis" : (locked ? "lock.fill" : "lock.open.fill"),
                label: lockPending ? (pending == "unlock" ? "Unlocking…" : "Locking…") : (locked ? "Unlock" : "Lock"),
                isActive: !locked || lockPending,
                tint: LucidTheme.goldBright,
                softFill: LucidTheme.goldSoft,
                border: LucidTheme.goldBorder
            )

            widgetActionButton(
                intent: ToggleClimateIntent(),
                symbol: climatePending ? "ellipsis" : (climateOn ? "fan.fill" : "fan"),
                label: climateLabel,
                isActive: climateOn || climatePending,
                tint: LucidTheme.climateTint(for: dir),
                softFill: LucidTheme.climateSoftFill(for: dir),
                border: LucidTheme.climateBorderColor(for: dir)
            )

            widgetActionButton(
                intent: ToggleKeylessDriveIntent(),
                symbol: keylessPending ? "ellipsis" : "key.fill",
                label: keylessPending ? (pending == "keyless_driving_off" ? "Stopping…" : "Starting…") : "Keyless",
                countdownDeadline: keylessPending ? nil : keylessDeadline,
                isActive: keylessOn || keylessPending,
                tint: LucidTheme.goldBright,
                softFill: LucidTheme.goldSoft,
                border: LucidTheme.goldBorder
            )
        }
    }

    private func widgetActionButton<I: AppIntent>(
        intent: I,
        symbol: String,
        label: String,
        countdownDeadline: Date? = nil,
        isActive: Bool,
        tint: Color,
        softFill: Color,
        border: Color
    ) -> some View {
        Button(intent: intent) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                if let deadline = countdownDeadline {
                    Text(deadline, style: .timer)
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else {
                    Text(label)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(isActive ? tint : LucidTheme.inkPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(isActive ? softFill : LucidTheme.surfaceSubtle)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(isActive ? border : LucidTheme.borderHairline, lineWidth: 1)
            )
            .invalidatableContent()
        }
        .buttonStyle(.borderless)
    }
}
