import SwiftUI

struct ChargingView: View {
    @Bindable var viewModel: AppViewModel

    @State private var limitDraft: Double = 80
    @State private var ampsDraft: Double = 48
    @State private var hasInitializedSliders: Bool = false

    var body: some View {
        ZStack {
            LucidTheme.backgroundDeep.ignoresSafeArea()

            if let v = viewModel.currentVehicle {
                ScrollView {
                    VStack(spacing: 16) {
                        chargingSessionStrip(vehicle: v)
                        chargeControlsCard(vehicle: v)
                        batteryPackHealthCard(vehicle: v)
                        chargingRecordsCard()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .refreshable {
                    await viewModel.refreshVehicles(silent: false)
                }
                .onAppear {
                    syncSliders(from: v)
                }
                .onChange(of: v.charging.limitPercent) { _, newVal in
                    if let newVal { limitDraft = Double(newVal) }
                }
                .onChange(of: v.charging.activeAcCurrentLimit) { _, newVal in
                    if let newVal { ampsDraft = Double(max(6, min(80, newVal))) }
                }
            }
        }
        .navigationTitle("Charging")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func syncSliders(from v: LucidVehicle) {
        guard !hasInitializedSliders else { return }
        hasInitializedSliders = true
        limitDraft = Double(v.charging.limitPercent ?? 80)
        ampsDraft = Double(max(6, min(80, v.charging.activeAcCurrentLimit ?? v.charging.energyAcCurrentLimit ?? 48)))
    }

    // MARK: Compact Live Charging Strip (avoids duplicating Overview's full SoC hero card)

    private func chargingSessionStrip(vehicle v: LucidVehicle) -> some View {
        let unit = viewModel.prefs.unit
        let charging = VehicleTelemetryRules.isCharging(v)
        let rateKw = v.charging.rateKw ?? 0
        let rateSpeed = unit == .miles
            ? "\(Int((v.charging.rateMph ?? 0).rounded())) mi/hr"
            : "\(Int(((v.charging.rateMph ?? 0) / VehicleTelemetryRules.kmToMi).rounded())) km/hr"

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    charging ? "Charging Active" : VehicleTelemetryRules.formatEnumLabel(v.charging.state),
                    systemImage: charging ? "bolt.fill" : "bolt.slash"
                )
                .font(.headline)
                .foregroundStyle(charging ? LucidTheme.sage : LucidTheme.inkPrimary)
                Spacer()
                Text(v.charging.energyType.map { "\($0) Power" } ?? "Standby")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LucidTheme.inkSecondary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                statBox("Power", String(format: "%.1f kW", rateKw), accent: charging ? LucidTheme.sage : LucidTheme.inkPrimary)
                statBox("Speed", rateSpeed)
                statBox("Time Left", VehicleTelemetryRules.formatMinutes(v.charging.minutesRemaining))
                statBox(
                    "Added",
                    (v.charging.sessionKwh ?? 0) > 0
                        ? String(format: "%.1f kWh", v.charging.sessionKwh ?? 0)
                        : "--"
                )
            }
        }
        .lucidCard()
    }

    private func statBox(_ label: String, _ value: String, accent: Color = LucidTheme.inkPrimary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(LucidTheme.inkMuted)
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(LucidTheme.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Controls Card

    private func chargeControlsCard(vehicle v: LucidVehicle) -> some View {
        let charging = VehicleTelemetryRules.isCharging(v)
        let notConnected = (v.charging.state ?? "").uppercased().contains("NOT_CONNECTED")
            || v.charging.state == "1" || v.charging.state == "0"

        return VStack(alignment: .leading, spacing: 16) {
            Text("Charge Controls")
                .font(.headline)
                .foregroundStyle(LucidTheme.inkPrimary)

            Toggle(isOn: Binding(
                get: { charging },
                set: { next in
                    Task {
                        await viewModel.sendCommand(
                            next ? "charge_start" : "charge_stop",
                            toastLabel: next ? "Charging started" : "Charging stopped"
                        )
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Charging Session")
                        .font(.subheadline.weight(.semibold))
                    Text(
                        charging
                            ? String(format: "Charging at %.1f kW", v.charging.rateKw ?? 0)
                            : (notConnected && !viewModel.isDemoMode ? "Plug in charger to start" : "Toggle on to resume charging")
                    )
                    .font(.caption)
                    .foregroundStyle(LucidTheme.inkSecondary)
                }
            }
            .disabled(notConnected && !viewModel.isDemoMode)

            Divider()

            // Charge Limit Slider (50% - 100%)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Charge Limit")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int(limitDraft))%")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(LucidTheme.goldBright)
                }
                Slider(value: $limitDraft, in: 50...100, step: 1)
                    .tint(LucidTheme.gold)
                Button("Apply Charge Limit") {
                    let pct = Int(limitDraft.rounded())
                    Task {
                        await viewModel.sendCommand(
                            "set_charge_limit",
                            params: ["limitPercent": .int(pct)],
                            toastLabel: "Charge limit set to \(pct)%"
                        )
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            }

            Divider()

            // AC Current Limit Slider (6A - 80A)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("AC Amperage Limit")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int(ampsDraft)) A")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(LucidTheme.goldBright)
                }
                Slider(value: $ampsDraft, in: 6...80, step: 1)
                    .tint(LucidTheme.gold)
                Button("Apply AC Limit") {
                    let amps = Int(ampsDraft.rounded())
                    Task {
                        await viewModel.sendCommand(
                            "set_ac_current_limit",
                            params: ["amps": .int(amps)],
                            toastLabel: "AC current limit set to \(amps) A"
                        )
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            }
        }
        .lucidCard()
    }

    // MARK: Pack Health & Battery Preconditioning

    private func batteryPackHealthCard(vehicle v: LucidVehicle) -> some View {
        let unit = viewModel.prefs.unit
        let preconRaw = (v.battery.preconditioningStatus ?? "").uppercased()
        let preconOn = VehicleTelemetryRules.isEnumOn(preconRaw) || preconRaw == "2"

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pack Health & Thermal")
                    .font(.headline)
                    .foregroundStyle(LucidTheme.inkPrimary)
                Spacer()
                if VehicleTelemetryRules.isColdBattery(v) {
                    StatusChip(
                        text: "Cold Battery",
                        symbol: "snowflake",
                        tint: LucidTheme.cool,
                        background: LucidTheme.coolSoft
                    )
                }
            }

            Toggle(isOn: Binding(
                get: { preconOn },
                set: { next in
                    Task {
                        await viewModel.sendCommand(
                            next ? "battery_precon_on" : "battery_precon_off",
                            toastLabel: next ? "Battery preconditioning started" : "Battery preconditioning stopped"
                        )
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DC Fast-Charge Preconditioning")
                        .font(.subheadline.weight(.semibold))
                    Text(preconOn ? "Heating battery pack for peak DC charge rate" : "Warm pack before arriving at a DC fast charger")
                        .font(.caption)
                        .foregroundStyle(LucidTheme.inkSecondary)
                }
            }

            Divider()

            row("Usable Energy", v.battery.kwhr.map { String(format: "%.2f kWh", $0) } ?? "--")
            row("Reported Capacity", v.battery.capacityKwhr.map { String(format: "%.2f kWh", $0) } ?? "--")
            row(
                "Cell Temp (Min / Max)",
                "\(VehicleTelemetryRules.formattedTemp(v.battery.minCellTemp, unit: unit)) / \(VehicleTelemetryRules.formattedTemp(v.battery.maxCellTemp, unit: unit))"
            )
            row("BMU Firmware", v.battery.bmuVersion ?? "--")
        }
        .lucidCard()
    }

    // MARK: Public Charging Records (CDRs)

    private func chargingRecordsCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Charging History (CDRs)")
                    .font(.headline)
                    .foregroundStyle(LucidTheme.inkPrimary)
                Spacer()
                Button("Sync") {
                    Task { await viewModel.loadExtras() }
                }
                .font(.caption.weight(.semibold))
            }

            if let records = viewModel.extras?.chargingRecords, !records.isEmpty {
                ForEach(records.prefix(8)) { rec in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rec.locationName ?? "Public Charger")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(LucidTheme.inkPrimary)
                            let subtitleParts: [String] = [
                                rec.locationCity,
                                rec.startTime.map { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .omitted) },
                                rec.chargeTimeSec.map { "\(Int(($0 / 60).rounded())) min" }
                            ].compactMap { $0 }.filter { !$0.isEmpty }
                            Text(subtitleParts.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(LucidTheme.inkSecondary)
                        }
                        Spacer()
                        Text(rec.totalEnergyKwh.map { String(format: "%.1f kWh", $0) } ?? "--")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(LucidTheme.goldBright)
                    }
                    .padding(.vertical, 4)
                }
            } else {
                Text("Tap Sync to fetch your charging schedule, OTA history, and DC fast-charging sessions.")
                    .font(.caption)
                    .foregroundStyle(LucidTheme.inkSecondary)
            }
        }
        .lucidCard()
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
                .font(.subheadline)
                .foregroundStyle(LucidTheme.inkSecondary)
            Spacer()
            Text(v)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(LucidTheme.inkPrimary)
        }
    }
}
