import SwiftUI

private enum HomeDrillDestination: Hashable {
    case charging
    case climate
    case trends
    case controls
    case location
    case vehicleInfo
}

struct OverviewView: View {
    @Bindable var viewModel: AppViewModel
    @Binding var showSettings: Bool

    @State private var navPath: [HomeDrillDestination] = []

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                LucidTheme.backgroundDeep.ignoresSafeArea()

                if let v = viewModel.currentVehicle {
                    ScrollView {
                        VStack(spacing: 16) {
                            if viewModel.isDemoMode {
                                demoBanner
                            }

                            heroCard(vehicle: v)
                            quickActionsGrid(vehicle: v)
                            if let alertText = openClosuresSummary(vehicle: v) {
                                openClosuresBanner(alertText)
                            }
                            homeNavigationList(vehicle: v)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 32)
                    }
                    .refreshable {
                        await viewModel.refreshVehicles(silent: false)
                    }
                } else {
                    ContentUnavailableView(
                        "No Vehicle Found",
                        systemImage: "car.fill",
                        description: Text("Pull to refresh or check your Lucid account.")
                    )
                }
            }
            .navigationTitle(viewModel.currentVehicle?.config.nickname ?? "Gravity GT")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: HomeDrillDestination.self) { dest in
                switch dest {
                case .charging:
                    ChargingView(viewModel: viewModel)
                case .climate:
                    ClimateView(viewModel: viewModel)
                case .trends:
                    TrendsView(viewModel: viewModel)
                case .controls:
                    ControlsView(viewModel: viewModel, sectionMode: .controlsAndSecurity)
                case .location:
                    ControlsView(viewModel: viewModel, sectionMode: .locationOnly)
                case .vehicleInfo:
                    VehicleInfoDetailView(viewModel: viewModel)
                }
            }
            .onChange(of: viewModel.selectedTab) { _, next in
                switch next {
                case .overview:
                    navPath = []
                case .charging:
                    navPath = [.charging]
                case .climate:
                    navPath = [.climate]
                case .controls:
                    navPath = [.controls]
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            GravityFloatingNavPill(
                viewModel: viewModel,
                showSettings: $showSettings,
                alsoSyncExtras: navPath.last == .charging
            )
            .padding(.trailing, 16)
        }
    }

    private func powerDotColor(_ v: LucidVehicle) -> Color {
        if VehicleTelemetryRules.isCharging(v) { return LucidTheme.sage }
        if VehicleTelemetryRules.isIdleSleepPowerState(v.system.powerState) { return LucidTheme.inkMuted }
        return LucidTheme.goldBright
    }

    private func compactPowerStateLabel(_ v: LucidVehicle, isCharging: Bool) -> String {
        let s = (v.system.powerState ?? "").uppercased()
        if isCharging {
            if s.contains("SLEEP") { return "Asleep" }
            if s.contains("LIVE") { return "Awake" }
        }
        return VehicleTelemetryRules.formatPowerState(v.system.powerState)
    }

    // MARK: Demo Banner

    private var demoBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(LucidTheme.goldBright)
            Text("Preview Mode")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LucidTheme.inkPrimary)
            Spacer()
            Menu {
                ForEach(DemoScenario.allCases) { scenario in
                    Button(scenario.rawValue) {
                        viewModel.switchDemoScenario(scenario)
                    }
                }
                Divider()
                Button("Sign In Live", role: .destructive) {
                    viewModel.signOut()
                }
            } label: {
                Label("Scenario", systemImage: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LucidTheme.goldBright)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(LucidTheme.goldSoft)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(LucidTheme.goldBorder, lineWidth: 1)
        )
    }

    // MARK: Hero Telemetry & Gravity Cutout Card

    @ViewBuilder
    private func heroCard(vehicle v: LucidVehicle) -> some View {
        let unit = viewModel.prefs.unit
        let soc = VehicleTelemetryRules.flooredSoC(v)
        let isCold = VehicleTelemetryRules.isColdBattery(v)
        let isCharging = VehicleTelemetryRules.isCharging(v)
        let isLocked = VehicleTelemetryRules.isLocked(v)
        let isClimate = VehicleTelemetryRules.isClimateActive(v)
        let limitTick = VehicleTelemetryRules.visibleChargeLimitPercent(v)
        let primaryKm = VehicleTelemetryRules.primaryRangeKm(v)
        let hasEstimated = v.range.estimatedRangeKm != nil
        let targetLabel = VehicleTelemetryRules.formattedTargetTemp(
            celsius: viewModel.effectiveTargetTempC,
            unit: unit
        )

        VStack(alignment: .leading, spacing: 14) {
            // Top Status Chips Row (only active alerts/states — no redundant Locked chip; tap Asleep pill to wake!)
            HStack(alignment: .top, spacing: 6) {
                ChipFlowLayout(spacing: 6, lineSpacing: 6) {
                    if !isLocked {
                        StatusChip(
                            text: "Unlocked",
                            symbol: "lock.open.fill",
                            tint: LucidTheme.amber,
                            background: LucidTheme.amberSoft
                        )
                    }

                    if isCharging {
                        let kw = v.charging.rateKw ?? 0
                        let rem = v.charging.minutesRemaining.flatMap { $0 > 0 ? VehicleTelemetryRules.formatMinutes($0) : nil }
                        let chipText: String = {
                            let rate = kw > 0 ? String(format: "%.1f kW", kw) : "Charging"
                            if let rem { return "\(rate) · \(rem) left" }
                            return rate
                        }()
                        Button {
                            navPath.append(.charging)
                        } label: {
                            StatusChip(
                                text: chipText,
                                symbol: "bolt.fill",
                                tint: LucidTheme.sage,
                                background: LucidTheme.sageSoft
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    if isClimate {
                        let dir = viewModel.climateDirection
                        let inStr = VehicleTelemetryRules.formattedTemp(v.cabin.interiorTemp, unit: unit, includeUnit: false)
                        let text: String = {
                            if dir == .on { return "At \(targetLabel)" }
                            return "\(dir.displayWord) \(inStr)→\(targetLabel)"
                        }()
                        Button {
                            navPath.append(.climate)
                        } label: {
                            StatusChip(
                                text: text,
                                symbol: dir == .on ? "checkmark.circle.fill" : dir.symbolName,
                                tint: dir == .on ? LucidTheme.sage : LucidTheme.climateTint(for: dir),
                                background: dir == .on ? LucidTheme.sageSoft : LucidTheme.climateSoftFill(for: dir)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    Task { await viewModel.sendCommand("wakeup", toastLabel: "Wake signal sent") }
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.busyCommands.contains("wakeup") {
                            ProgressView()
                                .scaleEffect(0.6)
                        } else {
                            Circle()
                                .fill(powerDotColor(v))
                                .frame(width: 6, height: 6)
                        }
                        Text(compactPowerStateLabel(v, isCharging: isCharging))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LucidTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(LucidTheme.surfaceSubtle)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.busyCommands.contains("wakeup"))
                .accessibilityLabel("Power state — tap to wake")
            }

            // Gravity Transparent Cutout Stage
            ZStack {
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [LucidTheme.gold.opacity(0.18), .clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: 140
                        )
                    )
                    .frame(height: 58)
                    .offset(y: 44)

                Image(viewModel.cutoutAssetName)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(height: 146)
                    .shadow(color: .black.opacity(0.28), radius: 14, y: 10)
            }

            // Primary Range + Floored SoC + Cold Snowflake
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(VehicleTelemetryRules.formattedDistance(km: primaryKm, unit: unit))
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundStyle(LucidTheme.inkPrimary)
                            .contentTransition(.numericText())
                        Text(unit.rawValue)
                            .font(.title3.weight(.medium))
                            .foregroundStyle(LucidTheme.inkSecondary)
                    }
                    HStack(spacing: 6) {
                        Text(hasEstimated ? "Live Projection" : "EPA Rated")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(LucidTheme.inkMuted)
                        if hasEstimated, let epaKm = v.range.epaRangeKm {
                            Text("· EPA \(VehicleTelemetryRules.formattedDistance(km: epaKm, unit: unit)) \(unit.rawValue)")
                                .font(.caption)
                                .foregroundStyle(LucidTheme.inkMuted)
                        }
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(soc.map { "\($0)%" } ?? "--%")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(isCharging ? LucidTheme.sage : LucidTheme.goldBright)
                            .contentTransition(.numericText())
                        if isCold {
                            Image(systemName: "snowflake")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(LucidTheme.cool)
                                .symbolEffect(.pulse)
                                .accessibilityLabel("Cold Battery")
                        }
                    }
                    if let kwh = v.battery.kwhr, let cap = v.battery.capacityKwhr {
                        Text(String(format: "%.1f / %.1f kWh", kwh, cap))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(LucidTheme.inkMuted)
                    } else if let kwh = v.battery.kwhr {
                        Text(String(format: "%.1f kWh", kwh))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(LucidTheme.inkMuted)
                    }
                }
            }

            // Shared SoC Progress Bar (cold-blue cap + <100% limit tick)
            SocProgressBar(
                socPercent: soc ?? 0,
                chargeLimitPercent: limitTick,
                isCharging: isCharging,
                isColdBattery: isCold,
                coldUnavailablePercent: VehicleTelemetryRules.coldUnavailableBarPercent(v),
                height: 9
            )

            // Telemetry Micro-Metrics Row
            HStack(spacing: 0) {
                metricCell(
                    label: "100% Est.",
                    value: {
                        guard let km = primaryKm, let s = v.battery.chargePercent, s > 2 else { return "--" }
                        return "\(VehicleTelemetryRules.formattedDistance(km: (km / s) * 100, unit: unit)) \(unit.rawValue)"
                    }()
                )
                Divider().frame(height: 26)
                metricCell(
                    label: "Efficiency",
                    value: {
                        guard let km = primaryKm, let kwh = v.battery.kwhr, kwh > 1 else { return "--" }
                        let dist = unit == .miles ? km * VehicleTelemetryRules.kmToMi : km
                        return String(format: "%.2f %@/kWh", dist / kwh, unit.rawValue)
                    }()
                )
                Divider().frame(height: 26)
                metricCell(
                    label: "Limit",
                    value: v.charging.limitPercent.map { "\($0)%" } ?? "--"
                )
                if let unavail = v.range.unavailableRangeKm, unavail >= 1.0 {
                    Divider().frame(height: 26)
                    metricCell(
                        label: "Cold Locked",
                        value: "\(VehicleTelemetryRules.formattedDistance(km: unavail, unit: unit, decimals: 1)) \(unit.rawValue)",
                        valueColor: LucidTheme.cool
                    )
                }
            }
        }
        .lucidCard(padding: 18, cornerRadius: 24)
    }

    private func metricCell(label: String, value: String, valueColor: Color = LucidTheme.inkPrimary) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(LucidTheme.inkMuted)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Quick Actions Grid

    @ViewBuilder
    private func quickActionsGrid(vehicle v: LucidVehicle) -> some View {
        let locked = VehicleTelemetryRules.isLocked(v)
        let climateOn = VehicleTelemetryRules.isClimateActive(v)
        let dir = viewModel.climateDirection
        let targetShort = VehicleTelemetryRules.formattedTargetTemp(
            celsius: viewModel.effectiveTargetTempC,
            unit: viewModel.prefs.unit,
            short: true
        )
        let keylessDeadline = viewModel.keylessDriveDeadline
        let keylessOn = keylessDeadline != nil || VehicleTelemetryRules.isKeylessActive(v)
        let isCharging = VehicleTelemetryRules.isCharging(v)
        let closures = viewModel.trustedClosures
        let lockBusy = viewModel.busyCommands.contains("lock") || viewModel.busyCommands.contains("unlock")
        let climateBusy = viewModel.busyCommands.contains("climate_on") || viewModel.busyCommands.contains("climate_off") || viewModel.busyCommands.contains("climate_keep")
        let keylessBusy = viewModel.busyCommands.contains("keyless_driving_on") || viewModel.busyCommands.contains("keyless_driving_off")

        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        LazyVGrid(columns: columns, spacing: 10) {
            QuickActionTile(
                title: locked ? "Unlock" : "Lock",
                subtitle: lockBusy
                    ? (viewModel.busyCommands.contains("unlock") ? "Unlocking…" : "Locking…")
                    : (locked ? "Locked" : "Unlocked"),
                symbol: locked ? "lock.fill" : "lock.open.fill",
                isActive: !locked,
                tint: LucidTheme.goldBright,
                softFill: LucidTheme.goldSoft,
                border: LucidTheme.goldBorder,
                isBusy: lockBusy
            ) {
                Task { await viewModel.toggleLock() }
            }

            QuickActionTile(
                title: "Climate",
                subtitle: climateBusy
                    ? (viewModel.busyCommands.contains("climate_off") ? "Stopping…" : "Starting…")
                    : (climateOn ? (dir == .on ? "At \(targetShort) ✓" : "\(dir.displayWord) · \(targetShort)") : "Off"),
                symbol: "fan.fill",
                isActive: climateOn,
                tint: LucidTheme.climateTint(for: dir),
                softFill: LucidTheme.climateSoftFill(for: dir),
                border: LucidTheme.climateBorderColor(for: dir),
                isBusy: climateBusy,
                spinSymbol: climateOn && !climateBusy
            ) {
                Task { await viewModel.toggleClimate() }
            }

            QuickActionTile(
                title: keylessOn ? "Cancel Key" : "Keyless",
                subtitle: keylessBusy
                    ? (viewModel.busyCommands.contains("keyless_driving_off") ? "Canceling…" : "Starting…")
                    : (keylessOn ? "Ready" : (isCharging ? "Unplug first" : "2 min drive")),
                countdownDeadline: keylessDeadline,
                symbol: "key.fill",
                isActive: keylessOn,
                tint: LucidTheme.goldBright,
                softFill: LucidTheme.goldSoft,
                border: LucidTheme.goldBorder,
                isBusy: keylessBusy
            ) {
                Task { await viewModel.toggleKeylessDrive() }
            }

            QuickActionTile(
                title: "Frunk",
                subtitle: closures.isFrunkOpen ? "Open" : "Closed",
                symbol: "suv.side.front.open.fill",
                isActive: closures.isFrunkOpen,
                tint: LucidTheme.amber,
                softFill: LucidTheme.amberSoft,
                border: LucidTheme.amber.opacity(0.45),
                isBusy: viewModel.busyCommands.contains("frunk_open") || viewModel.busyCommands.contains("frunk_close")
            ) {
                Task { await viewModel.toggleFrunk() }
            }

            QuickActionTile(
                title: "Trunk",
                subtitle: closures.isTrunkOpen ? "Open" : "Closed",
                symbol: "suv.side.rear.open.fill",
                isActive: closures.isTrunkOpen,
                tint: LucidTheme.amber,
                softFill: LucidTheme.amberSoft,
                border: LucidTheme.amber.opacity(0.45),
                isBusy: viewModel.busyCommands.contains("trunk_open") || viewModel.busyCommands.contains("trunk_close")
            ) {
                Task { await viewModel.toggleTrunk() }
            }

            let batPreconOn = VehicleTelemetryRules.isEnumOn(v.battery.preconditioningStatus)
                || v.battery.preconditioningStatus == "1"
            let batPreconBusy = viewModel.busyCommands.contains("battery_precon_on")
                || viewModel.busyCommands.contains("battery_precon_off")
            let batPreconSubtitle: String = {
                if batPreconBusy {
                    return viewModel.busyCommands.contains("battery_precon_off") ? "Stopping…" : "Starting…"
                }
                if batPreconOn {
                    if let mins = v.battery.preconditioningTimeRemaining, mins > 0 {
                        return "\(Int(mins.rounded()))m left"
                    }
                    return "Heating"
                }
                return "Off"
            }()

            QuickActionTile(
                title: "Bat. Precon",
                subtitle: batPreconSubtitle,
                symbol: "bolt.batteryblock.fill",
                isActive: batPreconOn,
                tint: LucidTheme.heat,
                softFill: LucidTheme.heatSoft,
                border: LucidTheme.heat.opacity(0.45),
                isBusy: batPreconBusy
            ) {
                Task {
                    await viewModel.sendCommand(
                        batPreconOn ? "battery_precon_off" : "battery_precon_on",
                        toastLabel: batPreconOn ? "Battery preconditioning stopped" : "Battery preconditioning started"
                    )
                }
            }
        }
    }

    // MARK: Open Closures Alert Banner (shown only if a door or window is open)

    private func openClosuresSummary(vehicle v: LucidVehicle) -> String? {
        var open: [String] = []
        for (name, raw) in [
            ("FL Door", v.body.frontLeftDoor),
            ("FR Door", v.body.frontRightDoor),
            ("RL Door", v.body.rearLeftDoor),
            ("RR Door", v.body.rearRightDoor),
        ] where VehicleTelemetryRules.isOpenClosure(raw) {
            open.append(name)
        }
        if VehicleTelemetryRules.isOpenClosure(v.body.allWindows) {
            open.append("Windows")
        }
        return open.isEmpty ? nil : "Open: \(open.joined(separator: ", "))"
    }

    private func openClosuresBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(LucidTheme.amber)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LucidTheme.inkPrimary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(LucidTheme.amberSoft)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(LucidTheme.amber.opacity(0.4), lineWidth: 1)
        )
    }

    // MARK: Tesla/Rivian Single-Home Drill-Down List

    private func homeNavigationList(vehicle v: LucidVehicle) -> some View {
        let unit = viewModel.prefs.unit
        let isCharging = VehicleTelemetryRules.isCharging(v)
        let isClimate = VehicleTelemetryRules.isClimateActive(v)
        let dir = viewModel.climateDirection
        let inTemp = VehicleTelemetryRules.formattedTemp(v.cabin.interiorTemp, unit: unit)
        let targetLabel = VehicleTelemetryRules.formattedTargetTemp(celsius: viewModel.effectiveTargetTempC, unit: unit, short: true)

        let chargingSummary: String = {
            if isCharging {
                let kw = v.charging.rateKw ?? 0
                let rem = VehicleTelemetryRules.formatMinutes(v.charging.minutesRemaining)
                return String(format: "%.1f kW · %@", kw, rem)
            }
            if let lim = v.charging.limitPercent {
                return "Limit \(lim)%"
            }
            return VehicleTelemetryRules.formatEnumLabel(v.charging.state)
        }()

        let climateSummary: String = {
            if isClimate {
                return dir == .on ? "On · \(targetLabel)" : "\(dir.displayWord) · \(inTemp) → \(targetLabel)"
            }
            return "Cabin \(inTemp)"
        }()

        let controlsSummary: String = {
            let ride = VehicleTelemetryRules.formatEnumLabel(v.body.rideHeight)
            let sentryOn = v.sentry.isActive == true || VehicleTelemetryRules.isEnumOn(v.sentry.enablement) || v.sentry.enablement == "1"
            let halo = v.sentry.isActive == true ? "Halo Active" : (sentryOn ? "Halo Standby" : "Halo Off")
            return "\(ride) · \(halo)"
        }()

        let tiresWarn = [v.chassis.tires?.fl, v.chassis.tires?.fr, v.chassis.tires?.rl, v.chassis.tires?.rr]
            .contains { $0?.hasWarning == true }
        let tiresSummary: String = {
            if tiresWarn { return "Low Pressure" }
            if let odo = v.chassis.odometerKm {
                return "Normal · \(VehicleTelemetryRules.formattedDistance(km: odo, unit: unit)) \(unit.rawValue)"
            }
            return "Tires & Specs"
        }()

        return VStack(spacing: 0) {
            homeDrillRow(
                title: "Charging",
                subtitle: chargingSummary,
                symbol: "bolt.fill",
                tint: isCharging ? LucidTheme.sage : LucidTheme.inkSecondary,
                destination: .charging
            )
            Divider().padding(.leading, 46)
            homeDrillRow(
                title: "Climate",
                subtitle: climateSummary,
                symbol: "fan.fill",
                tint: isClimate ? LucidTheme.climateTint(for: dir) : LucidTheme.inkSecondary,
                spinSymbol: isClimate,
                destination: .climate
            )
            Divider().padding(.leading, 46)
            homeDrillRow(
                title: "Trends & Energy",
                subtitle: "Battery, efficiency, idle drain & cabin temp",
                symbol: "chart.xyaxis.line",
                tint: LucidTheme.goldBright,
                destination: .trends
            )
            Divider().padding(.leading, 46)
            homeDrillRow(
                title: "Controls & Security",
                subtitle: controlsSummary,
                symbol: "slider.horizontal.3",
                tint: LucidTheme.goldBright,
                destination: .controls
            )
            Divider().padding(.leading, 46)
            homeDrillRow(
                title: "Location & Navigation",
                subtitle: v.gps.latitude != nil ? "Map · Send destination" : "Send destination",
                symbol: "location.fill",
                tint: LucidTheme.goldBright,
                destination: .location
            )
            Divider().padding(.leading, 46)
            homeDrillRow(
                title: "Tires & Vehicle Info",
                subtitle: tiresSummary,
                symbol: "gauge.with.dots.needle.67percent",
                tint: tiresWarn ? LucidTheme.coral : LucidTheme.inkSecondary,
                destination: .vehicleInfo
            )
        }
        .lucidCard(padding: 4, cornerRadius: 20)
    }

    private func homeDrillRow(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        spinSymbol: Bool = false,
        destination: HomeDrillDestination
    ) -> some View {
        NavigationLink(value: destination) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .symbolEffect(.rotate, options: .repeating, isActive: spinSymbol)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LucidTheme.inkPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(LucidTheme.inkSecondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LucidTheme.inkMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Vehicle Info & Tires Detail (for Single-Home Drill-Down)

private struct VehicleInfoDetailView: View {
    @Bindable var viewModel: AppViewModel
    @State private var vinRevealed: Bool = false

    var body: some View {
        ZStack {
            LucidTheme.backgroundDeep.ignoresSafeArea()
            if let v = viewModel.currentVehicle {
                let unit = viewModel.prefs.unit
                let tires = v.chassis.tires
                let vin: String = {
                    guard let raw = v.config.vin, !raw.isEmpty else { return "--" }
                    if vinRevealed || raw.count < 10 { return raw }
                    return "\(raw.prefix(6))•••••\(raw.suffix(4))"
                }()

                ScrollView {
                    VStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Tire Pressures")
                                    .font(.headline)
                                    .foregroundStyle(LucidTheme.inkPrimary)
                                Spacer()
                                Text(unit == .miles ? "PSI" : "bar")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LucidTheme.inkMuted)
                            }
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                tireBox("Front Left", tires?.fl, unit: unit)
                                tireBox("Front Right", tires?.fr, unit: unit)
                                tireBox("Rear Left", tires?.rl, unit: unit)
                                tireBox("Rear Right", tires?.rr, unit: unit)
                            }
                        }
                        .lucidCard()

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Specs & Software")
                                    .font(.headline)
                                    .foregroundStyle(LucidTheme.inkPrimary)
                                Spacer()
                                Button(vinRevealed ? "Hide VIN" : "Show VIN") {
                                    vinRevealed.toggle()
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LucidTheme.goldBright)
                            }
                            infoRow("Model", [VehicleTelemetryRules.formatEnumLabel(v.config.model), VehicleTelemetryRules.formatEnumLabel(v.config.variant)].filter { $0 != "--" }.joined(separator: " "))
                            Divider()
                            infoRow("Paint & Trim", [VehicleTelemetryRules.formatEnumLabel(v.config.paintColor), VehicleTelemetryRules.formatEnumLabel(v.config.look)].filter { $0 != "--" }.joined(separator: " · "))
                            Divider()
                            infoRow("Odometer", v.chassis.odometerKm != nil ? "\(VehicleTelemetryRules.formattedDistance(km: v.chassis.odometerKm, unit: unit)) \(unit.rawValue)" : "--")
                            Divider()
                            infoRow("Software", v.chassis.softwareVersion?.isEmpty == false ? (v.chassis.softwareVersion ?? "--") : "--")
                            Divider()
                            HStack(spacing: 8) {
                                Text("VIN")
                                    .font(.subheadline)
                                    .foregroundStyle(LucidTheme.inkSecondary)
                                Spacer()
                                Text(vin)
                                    .font(.subheadline.weight(.semibold).monospaced())
                                    .foregroundStyle(LucidTheme.inkPrimary)
                                    .textSelection(.enabled)
                                if let rawVin = v.config.vin, !rawVin.isEmpty {
                                    Button {
                                        UIPasteboard.general.string = rawVin
                                        viewModel.showToast("VIN copied to clipboard", kind: .success)
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(LucidTheme.goldBright)
                                            .padding(6)
                                            .background(LucidTheme.goldSoft)
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Copy VIN")
                                }
                            }
                        }
                        .lucidCard()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .refreshable {
                    await viewModel.refreshVehicles(silent: false)
                }
            }
        }
        .navigationTitle("Tires & Vehicle Info")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tireBox(_ title: String, _ reading: TireReading?, unit: DistanceUnit) -> some View {
        let warn = reading?.hasWarning == true
        let value: String = {
            guard let p = reading?.pressure else { return "--" }
            if unit == .miles, let psi = p.psi { return String(format: "%.1f PSI", psi) }
            if let bar = p.bar { return String(format: "%.2f bar", bar) }
            return "--"
        }()
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(LucidTheme.inkMuted)
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(warn ? LucidTheme.coral : LucidTheme.inkPrimary)
            Text(reading?.pressure != nil ? (warn ? "Low Pressure" : "Normal") : "Asleep")
                .font(.caption2)
                .foregroundStyle(warn ? LucidTheme.coral : LucidTheme.inkSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(warn ? LucidTheme.coralSoft : LucidTheme.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func infoRow(_ key: String, _ val: String) -> some View {
        HStack {
            Text(key)
                .font(.subheadline)
                .foregroundStyle(LucidTheme.inkSecondary)
            Spacer()
            Text(val)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LucidTheme.inkPrimary)
        }
    }
}

// MARK: - Reusable Subviews

private struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width
            maxRowWidth = max(maxRowWidth, x)
            x += spacing
            rowHeight = max(rowHeight, size.height)
        }
        let finalWidth = maxWidth.isFinite ? maxWidth : maxRowWidth
        return CGSize(width: finalWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct StatusChip: View {
    let text: String
    let symbol: String
    let tint: Color
    let background: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(background)
        .clipShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct QuickActionTile: View {
    let title: String
    let subtitle: String
    var countdownDeadline: Date? = nil
    let symbol: String
    let isActive: Bool
    let tint: Color
    let softFill: Color
    let border: Color
    let isBusy: Bool
    var spinSymbol: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if isBusy {
                        ProgressView()
                            .tint(isActive ? tint : LucidTheme.inkPrimary)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(isActive ? tint : LucidTheme.inkPrimary)
                            .symbolEffect(.rotate, options: .repeating, isActive: spinSymbol)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(height: 24)

                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LucidTheme.inkPrimary)
                    .lineLimit(1)

                if let deadline = countdownDeadline, !isBusy {
                    Text(deadline, style: .timer)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(isActive ? tint : LucidTheme.inkSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .padding(.horizontal, 6)
            .background(isActive ? softFill : LucidTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isActive ? border : LucidTheme.borderHairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }
}
