import SwiftUI

struct ClimateView: View {
    @Bindable var viewModel: AppViewModel

    private enum ClimateModeOption: String, CaseIterable, Identifiable {
        case off = "Off"
        case precondition = "Precondition"
        case keep = "Keep Temp"
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            LucidTheme.backgroundDeep.ignoresSafeArea()

            if let v = viewModel.currentVehicle {
                ScrollView {
                    VStack(spacing: 16) {
                        cabinClimateCard(vehicle: v)
                        comfortTogglesCard(vehicle: v)
                        steeringHeaterCard(vehicle: v)
                        seatsClimateCard(vehicle: v)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 44)
                }
                .refreshable {
                    await viewModel.refreshVehicles(silent: false)
                }
            }
        }
        .navigationTitle("Climate")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Cabin Climate Master Control

    private func cabinClimateCard(vehicle v: LucidVehicle) -> some View {
        let unit = viewModel.prefs.unit
        let active = VehicleTelemetryRules.isClimateActive(v)
        let dir = viewModel.climateDirection
        let targetC = viewModel.effectiveTargetTempC
        let targetLabel = VehicleTelemetryRules.formattedTargetTemp(celsius: targetC, unit: unit)
        let inTemp = VehicleTelemetryRules.formattedTemp(v.cabin.interiorTemp, unit: unit)
        let exTemp = v.cabin.exteriorTempGlitch == true
            ? "Sensor Glitch"
            : VehicleTelemetryRules.formattedTemp(v.cabin.exteriorTemp, unit: unit)

        let currentMode: ClimateModeOption = {
            let pwr = (v.hvac.power ?? "").uppercased()
            if pwr.contains("KEEP") || pwr == "6" { return .keep }
            if active { return .precondition }
            return .off
        }()

        let climateBusy = viewModel.busyCommands.contains("climate_on")
            || viewModel.busyCommands.contains("climate_off")
            || viewModel.busyCommands.contains("climate_keep")

        return VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cabin Temperature")
                        .font(.headline)
                        .foregroundStyle(LucidTheme.inkPrimary)
                    Text("Cabin \(inTemp) · Outside \(exTemp)")
                        .font(.caption)
                        .foregroundStyle(LucidTheme.inkSecondary)
                }
                Spacer()
                if climateBusy {
                    HStack(spacing: 5) {
                        ProgressView()
                            .scaleEffect(0.7)
                            .tint(LucidTheme.goldBright)
                        Text(viewModel.busyCommands.contains("climate_off") ? "Stopping…" : "Starting…")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LucidTheme.goldBright)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(LucidTheme.goldSoft)
                    .clipShape(Capsule())
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: active ? "fan.fill" : "fan")
                            .font(.system(size: 10, weight: .semibold))
                            .symbolEffect(.rotate, options: .repeating, isActive: active)
                        Text(!active
                            ? "Off"
                            : (dir == .on ? "On · \(targetLabel)" : "\(dir.displayWord) → \(targetLabel)"))
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(active ? LucidTheme.climateTint(for: dir) : LucidTheme.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(active ? LucidTheme.climateSoftFill(for: dir) : LucidTheme.surfaceSubtle)
                    .clipShape(Capsule())
                    .fixedSize(horizontal: true, vertical: false)
                }
            }

            // Large Stepper (sends exact unrounded Celsius: (F - 32) * 5 / 9)
            HStack(spacing: 28) {
                Button {
                    viewModel.stepTargetTemperature(delta: -1)
                } label: {
                    Image(systemName: "minus")
                        .font(.title3.weight(.bold))
                        .frame(width: 48, height: 48)
                        .background(LucidTheme.surfaceElevated)
                        .foregroundStyle(LucidTheme.inkPrimary)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(LucidTheme.borderHairline, lineWidth: 1))
                }
                .accessibilityLabel("Decrease Temperature")

                VStack(spacing: 2) {
                    Text(targetLabel)
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .foregroundStyle(active ? LucidTheme.climateTint(for: dir) : LucidTheme.inkPrimary)
                        .contentTransition(.numericText())
                    Text("Target")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(LucidTheme.inkMuted)
                }
                .frame(minWidth: 110)

                Button {
                    viewModel.stepTargetTemperature(delta: 1)
                } label: {
                    Image(systemName: "plus")
                        .font(.title3.weight(.bold))
                        .frame(width: 48, height: 48)
                        .background(LucidTheme.surfaceElevated)
                        .foregroundStyle(LucidTheme.inkPrimary)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(LucidTheme.borderHairline, lineWidth: 1))
                }
                .accessibilityLabel("Increase Temperature")
            }
            .padding(.vertical, 4)

            // Segmented Off / Precondition / Keep Temp
            Picker("Climate Mode", selection: Binding(
                get: { currentMode },
                set: { next in
                    Task {
                        switch next {
                        case .off:
                            await viewModel.sendCommand("climate_off", toastLabel: "Cabin climate turned off")
                        case .precondition:
                            await viewModel.sendCommand(
                                "climate_on",
                                params: ["tempC": .double(viewModel.prefs.targetTempC)],
                                toastLabel: "Cabin preconditioning started"
                            )
                        case .keep:
                            await viewModel.sendCommand(
                                "climate_keep",
                                params: ["tempC": .double(viewModel.prefs.targetTempC)],
                                toastLabel: "Keep Temp enabled"
                            )
                        }
                    }
                }
            )) {
                ForEach(ClimateModeOption.allCases) { opt in
                    Text(opt.rawValue).tag(opt)
                }
            }
            .pickerStyle(.segmented)
        }
        .lucidCard()
    }

    // MARK: Defrost, Max A/C, Creature Comfort

    private func comfortTogglesCard(vehicle v: LucidVehicle) -> some View {
        let defrostOn = VehicleTelemetryRules.isEnumOn(v.hvac.defrost) || v.hvac.defrost == "1"
        let maxAcOn = VehicleTelemetryRules.isEnumOn(v.hvac.maxAcStatus) || v.hvac.maxAcStatus == "2"
        let creatureOn = VehicleTelemetryRules.isEnumOn(v.hvac.creatureComfort) || v.hvac.creatureComfort == "2"

        return VStack(alignment: .leading, spacing: 14) {
            Text("Cabin Modes")
                .font(.headline)
                .foregroundStyle(LucidTheme.inkPrimary)

            Toggle(isOn: Binding(
                get: { defrostOn },
                set: { next in
                    Task { await viewModel.sendCommand(next ? "defrost_on" : "defrost_off", toastLabel: next ? "Defrost on" : "Defrost off") }
                }
            )) {
                Label("Defrost Glass", systemImage: "windshield.front.and.heat.waves")
                    .font(.subheadline.weight(.medium))
            }

            Divider()

            Toggle(isOn: Binding(
                get: { maxAcOn },
                set: { next in
                    Task { await viewModel.sendCommand(next ? "max_ac_on" : "max_ac_off", toastLabel: next ? "Max A/C on" : "Max A/C off") }
                }
            )) {
                Label("Max A/C", systemImage: "snowflake")
                    .font(.subheadline.weight(.medium))
            }

            Divider()

            Toggle(isOn: Binding(
                get: { creatureOn },
                set: { next in
                    Task { await viewModel.sendCommand(next ? "creature_comfort_on" : "creature_comfort_off", toastLabel: next ? "Creature Comfort enabled" : "Creature Comfort off") }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Creature Comfort (Pet Mode)", systemImage: "pawprint.fill")
                        .font(.subheadline.weight(.medium))
                    Text("Maintains safe cabin temperature while parked")
                        .font(.caption)
                        .foregroundStyle(LucidTheme.inkSecondary)
                }
            }
        }
        .lucidCard()
    }

    // MARK: Steering Wheel Heater

    private func steeringHeaterCard(vehicle v: LucidVehicle) -> some View {
        let raw = (v.hvac.steeringHeaterLevel ?? v.hvac.steeringHeater ?? "OFF").uppercased()
        let level: Int = {
            if raw.contains("3") || raw.contains("HIGH") { return 3 }
            if raw.contains("2") || raw.contains("MED") { return 2 }
            if raw.contains("1") || raw.contains("LOW") { return 1 }
            return 0
        }()
        let labels = ["Off", "Low", "Med", "High"]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Heated Steering Wheel", systemImage: "steeringwheel.and.heat.waves")
                    .font(.headline)
                    .foregroundStyle(LucidTheme.inkPrimary)
                Spacer()
                Text(labels[level])
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(level > 0 ? LucidTheme.heat : LucidTheme.inkMuted)
            }

            Picker("Steering Heater", selection: Binding(
                get: { level },
                set: { next in
                    Task {
                        await viewModel.sendCommand(
                            "steering_heater",
                            params: ["level": .int(next)],
                            toastLabel: "Steering heater: \(labels[next])"
                        )
                    }
                }
            )) {
                ForEach(0..<4, id: \.self) { idx in
                    Text(labels[idx]).tag(idx)
                }
            }
            .pickerStyle(.segmented)
        }
        .lucidCard()
    }

    // MARK: Seat Heat & Ventilation

    private func seatsClimateCard(vehicle v: LucidVehicle) -> some View {
        let seats = v.hvac.seats
        return VStack(alignment: .leading, spacing: 12) {
            Text("Seats (Tap to Cycle Off → Low → Med → High)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LucidTheme.inkPrimary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                seatButton("Driver Heat", paramKey: "driverHeat", raw: seats?.driverHeatBack, isHeat: true)
                seatButton("Passenger Heat", paramKey: "passengerHeat", raw: seats?.passengerHeatBack, isHeat: true)
                seatButton("Driver Vent", paramKey: "driverVent", raw: seats?.driverVentBack, isHeat: false)
                seatButton("Passenger Vent", paramKey: "passengerVent", raw: seats?.passengerVentBack, isHeat: false)
            }

            HStack(spacing: 10) {
                seatButton("Rear L", paramKey: "rearLeftHeat", raw: seats?.rearLeftHeat, isHeat: true)
                seatButton("Rear C", paramKey: "rearCenterHeat", raw: seats?.rearCenterHeat, isHeat: true)
                seatButton("Rear R", paramKey: "rearRightHeat", raw: seats?.rearRightHeat, isHeat: true)
            }
        }
        .lucidCard()
    }

    private func seatButton(_ title: String, paramKey: String, raw: String?, isHeat: Bool) -> some View {
        let label = normalizedSeatLevel(raw)
        let active = label != "Off"
        let cycle = ["off", "low", "medium", "high"]
        let currentKey = label == "Med" ? "medium" : label.lowercased()
        let nextKey = cycle[((cycle.firstIndex(of: currentKey) ?? 0) + 1) % cycle.count]

        return Button {
            Task {
                await viewModel.sendCommand(
                    "seat_climate",
                    params: [paramKey: .string(nextKey)],
                    toastLabel: "\(title): \(nextKey.capitalized)"
                )
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: isHeat ? "carseat.left.and.heat.waves.fill" : "wind")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(active ? (isHeat ? LucidTheme.heat : LucidTheme.cool) : LucidTheme.inkSecondary)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LucidTheme.inkPrimary)
                    .lineLimit(1)
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(active ? (isHeat ? LucidTheme.heat : LucidTheme.cool) : LucidTheme.inkMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(active ? (isHeat ? LucidTheme.heatSoft : LucidTheme.coolSoft) : LucidTheme.surfaceSubtle)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func normalizedSeatLevel(_ raw: String?) -> String {
        let s = (raw ?? "").uppercased()
        if s.contains("HIGH") || s == "5" { return "High" }
        if s.contains("MED") || s == "4" { return "Med" }
        if s.contains("LOW") || s == "3" { return "Low" }
        return "Off"
    }
}
