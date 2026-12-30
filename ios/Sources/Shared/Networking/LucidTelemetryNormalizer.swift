import Foundation
import LucidProto

// MARK: - On-Device Telemetry Normalizer (Direct Lucid REST + gRPC Protobuf -> LucidVehicle)

public enum LucidTelemetryNormalizer {
    private static let tirePressureMaxBar: Double = 6.3
    private static let chargeSessionTimeMax: Double = 65535.0
    private static let kmToMi: Double = VehicleTelemetryRules.kmToMi
    private static let barToPsi: Double = 14.5037738

    public static func normalizeProtoVehicle(_ vehicle: Mobilegateway_Protos_Vehicle) -> LucidVehicle {
        var options = JSONEncodingOptions()
        options.preserveProtoFieldNames = false
        if let data = try? vehicle.jsonUTF8Data(options: options),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return normalizeRawVehicle(obj)
        }
        // Minimal fallback if JSON roundtrip fails
        return LucidVehicle(
            vehicleId: vehicle.vehicleID,
            accessLevel: String(vehicle.accessLevel.rawValue),
            bmsSentinel: false,
            config: VehicleConfig(
                vin: vehicle.config.vin,
                model: String(vehicle.config.model.rawValue),
                variant: String(vehicle.config.variant.rawValue),
                nickname: vehicle.config.nickname.isEmpty ? "Lucid Gravity" : vehicle.config.nickname
            ),
            range: VehicleRange(),
            battery: VehicleBattery(),
            charging: VehicleCharging(),
            cabin: VehicleCabin(),
            hvac: VehicleHVAC(),
            body: VehicleBody(),
            chassis: VehicleChassis(),
            gps: VehicleGPS(),
            sentry: VehicleSentry(),
            softwareUpdate: VehicleSoftwareUpdate(),
            system: VehicleSystem(powerState: String(vehicle.state.power.rawValue))
        )
    }

    public static func normalizeRawVehicle(_ raw: [String: Any]) -> LucidVehicle {
        let vehicleId = pickString(raw, "vehicleId", "vehicle_id") ?? ""
        let accessLevel = pickEnum(raw, "accessLevel", "access_level")
        let cfg = pickDict(raw, "vehicleConfig", "config") ?? [:]
        let st = pickDict(raw, "vehicleState", "state") ?? [:]

        let bat = pickDict(st, "batteryState", "battery") ?? [:]
        let cabin = pickDict(st, "cabinState", "cabin") ?? [:]
        let body = pickDict(st, "bodyState", "body") ?? [:]
        let chassis = pickDict(st, "chassisState", "chassis") ?? [:]
        let chg = pickDict(st, "chargingState", "charging") ?? [:]
        let gps = pickDict(st, "gps") ?? [:]
        let gpsLoc = pickDict(gps, "location") ?? [:]
        let hvac = pickDict(st, "hvacStatus", "hvacState", "hvac") ?? [:]
        let seatClimate = pickDict(hvac, "seats", "seatClimateState", "seat_climate_state") ?? [:]
        let sw = pickDict(st, "softwareUpdate", "software_update") ?? [:]
        let alarm = pickDict(st, "alarmState", "alarm") ?? [:]
        let sentry = pickDict(st, "sentryState", "sentry_state") ?? [:]
        let sentryActive = pickDict(sentry, "sentryActiveState", "sentry_active_state") ?? [:]
        let tcu = pickDict(st, "tcuState", "tcu") ?? [:]
        let tcuNet = pickDict(st, "tcuInternetStatus", "tcuInternetState", "tcu_internet") ?? [:]
        let mobileReq = pickDict(st, "mobileAppReqStatus", "mobileAppReqState", "mobile_app_request") ?? [:]
        let windows = pickDict(body, "windowPosition", "window_position") ?? [:]
        let notifications = pickDict(st, "notifications") ?? [:]

        // Filter CAN-bus BMS sleep/wake sentinel values (0xFF = 255%, 0xFFFF = 65.535 kWh, etc.)
        let rawChargePercent = pickDouble(bat, "chargePercent", "charge_percent")
        let rawCapacityKwhr = pickDouble(bat, "capacityKwHr", "capacity_kwhr", "capacity_kw_hr")
        let rawKwhr = pickDouble(bat, "kwHr", "kwhr", "kw_hr")

        let bmsSentinel: Bool =
            (rawChargePercent.map { $0 < -0.5 || $0 > 100.5 } ?? false) ||
            (rawKwhr.map { $0 < 0 || $0 > 220 } ?? false) ||
            (rawCapacityKwhr.map { abs($0 - 65.535) <= 0.05 || $0 > 220 } ?? false)

        let chargePercent: Double? = bmsSentinel ? nil : clampPct(rawChargePercent, min: 0, max: 100)

        let capacityKwhr: Double? = {
            guard !bmsSentinel, let v = rawCapacityKwhr, v >= 70, v <= 220, abs(v - 65.535) > 0.05 else {
                return nil
            }
            return roundTo(v, decimals: 2)
        }()

        let kwhr: Double? = {
            guard !bmsSentinel, let v = rawKwhr, v >= 0, v <= 220 else { return nil }
            if let cap = capacityKwhr, v > cap * 1.1 { return nil }
            return roundTo(v, decimals: 2)
        }()

        // Range Projection (Gravity real-world estimated range in km -> mi)
        let rangeProjRaw = findRangeProjection(raw)
        let rawEstKm = rangeProjRaw.flatMap { pickDouble($0, "estimatedRange", "estimated_range") }
            ?? findEstimatedRangeKm(raw)
        let estimatedRangeKm = bmsSentinel ? nil : validRange(rawEstKm, min: 0, max: 1200)

        let rawEpaKm = pickDouble(bat, "remainingRange", "remaining_range", "range")
        let epaRangeKm = bmsSentinel ? nil : validRange(rawEpaKm, min: 0, max: 1200)

        let rawUnavailKm = pickDouble(bat, "unavailableRange", "unavailable_range")
        let unavailableRangeKm = bmsSentinel ? nil : validRange(rawUnavailKm, min: 0, max: 500)

        let estimatedRangeMi = estimatedRangeKm.map { roundTo($0 * kmToMi, decimals: 1) }
        let epaRangeMi = epaRangeKm.map { roundTo($0 * kmToMi, decimals: 1) }
        let unavailableRangeMi = unavailableRangeKm.map { roundTo($0 * kmToMi, decimals: 1) }

        let fullEstimatedRangeMi: Double? = {
            guard let mi = estimatedRangeMi, let soc = chargePercent, soc > 2 else { return nil }
            return ((mi / soc) * 100.0).rounded()
        }()
        let fullEpaRangeMi: Double? = {
            guard let mi = epaRangeMi, let soc = chargePercent, soc > 2 else { return nil }
            return ((mi / soc) * 100.0).rounded()
        }()
        let impliedMiPerKwh: Double? = {
            guard let k = kwhr, k > 1 else { return nil }
            if let est = estimatedRangeMi { return roundTo(est / k, decimals: 2) }
            if let epa = epaRangeMi { return roundTo(epa / k, decimals: 2) }
            return nil
        }()

        let odometerKm = validRange(pickDouble(chassis, "odometer", "odometerKm", "odometer_km"), min: 0, max: 2_000_000)
        let odometerMi = odometerKm.map { roundTo($0 * kmToMi, decimals: 1) }

        let sessionMinsRaw = pickDouble(chg, "sessionMinutesRemaining", "session_minutes_remaining")
        let sessionMinutesRemaining: Double? = {
            guard let m = sessionMinsRaw, m < chargeSessionTimeMax else { return nil }
            return m
        }()

        let preconTimeRaw = pickDouble(bat, "batteryPreconTimeRemaining", "preconditioning_time_remaining", "preconditioningTimeRemaining")
        let preconTimeRemaining: Double? = {
            guard let t = preconTimeRaw, t < 255 else { return nil }
            return t
        }()

        let exteriorTempRaw = pickDouble(cabin, "exteriorTemp", "exterior_temp")
        let exteriorTempGlitch = exteriorTempRaw.map { $0 > 85 || $0 < -50 } ?? false
        let exteriorTemp = normalizeTempC(exteriorTempRaw)
        let interiorTemp = normalizeTempC(pickDouble(cabin, "interiorTemp", "interior_temp"))
        let maxCellTemp = normalizeTempC(pickDouble(bat, "maxCellTemp", "max_cell_temp"))
        let minCellTemp = normalizeTempC(pickDouble(bat, "minCellTemp", "min_cell_temp"))

        // Cold-battery detection (matches lucidClient.js)
        let chargeNotice = pickEnum(notifications, "chargingGeneralStatus", "charging_general_status") ?? ""
        let batChargeNotice = pickEnum(notifications, "batteryChargeStatus", "battery_charge_status") ?? ""
        let tempPreconNotice = chargeNotice.contains("TEMP_PRECON")
            || batChargeNotice.contains("TEMP_PRECON")
            || chargeNotice == "5"
            || batChargeNotice == "5"

        let hasColdUnavailableRange = (unavailableRangeKm ?? 0) >= VehicleTelemetryRules.coldUnavailableRangeThresholdKm
        let coldBattery: Bool = {
            if tempPreconNotice { return true }
            if let minC = minCellTemp?.c {
                return minC <= VehicleTelemetryRules.coldBatteryTempC || (hasColdUnavailableRange && minC <= 15.0)
            }
            if hasColdUnavailableRange { return true }
            if let extC = exteriorTemp?.c {
                return extC <= VehicleTelemetryRules.coldBatteryTempC
            }
            return false
        }()

        let chargingAccounts = (cfg["chargingAccounts"] ?? cfg["charging_accounts"]) as? [[String: Any]] ?? []
        let primaryEmaId = pickString(cfg, "emaId", "ema_id")
            ?? chargingAccounts.first.flatMap { pickString($0, "emaId", "ema_id", "emaid") }

        let bmuMajor = pickInt(bat, "bmuSoftwareVersionMajor", "bmu_software_version_major")
        let bmuMinor = pickInt(bat, "bmuSoftwareVersionMinor", "bmu_software_version_minor")
        let bmuMicro = pickInt(bat, "bmuSoftwareVersionMicro", "bmu_software_version_micro")
        let bmuVersion: String? = {
            guard let maj = bmuMajor, let min = bmuMinor, let mic = bmuMicro else { return nil }
            return "\(maj).\(min).\(mic)"
        }()

        let limitPercent: Int? = {
            let rawLimit = clampPct(pickDouble(chg, "chargeLimitPercent", "charge_limit_percent", "chargeLimitPct"), min: 50, max: 100)
                ?? clampPct(pickDouble(chg, "mobileChargingTargetSoeRequest", "mobile_charging_target_soe_request"), min: 50, max: 100)
            return rawLimit.map { Int($0.rounded()) }
        }()

        let setTempRaw = validRange(
            pickDouble(hvac, "frontLeftSetTemp", "frontLeftSetTemperature", "front_left_set_temperature", "setTemperature", "targetTemperature"),
            min: 10,
            max: 35
        )

        let inactiveReasons: [String] = sentryActive.compactMap { key, val -> String? in
            guard key.lowercased().contains("inactive"), (val as? Bool) == true else { return nil }
            let stripped = key
                .replacingOccurrences(of: "inactive_reason_", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "inactiveReason", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "_", with: " ")
            return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        }.sorted()

        return LucidVehicle(
            vehicleId: vehicleId,
            accessLevel: accessLevel,
            bmsSentinel: bmsSentinel,
            config: VehicleConfig(
                vin: pickString(cfg, "vin") ?? "",
                model: pickEnum(cfg, "model") ?? "GRAVITY",
                variant: pickEnum(cfg, "modelVariant", "variant") ?? "",
                nickname: pickString(cfg, "nickname").flatMap { $0.isEmpty ? nil : $0 } ?? "Lucid Gravity",
                paintColor: pickEnum(cfg, "paintColor", "paint_color") ?? "",
                interior: pickEnum(cfg, "interior") ?? "",
                wheels: pickEnum(cfg, "wheels") ?? "",
                look: pickEnum(cfg, "look") ?? "",
                roof: pickEnum(cfg, "roof") ?? "",
                rearSeatConfig: pickEnum(cfg, "rearSeatConfig", "rear_seat_config") ?? "",
                batteryType: pickEnum(cfg, "battery") ?? "",
                edition: pickEnum(cfg, "edition") ?? "",
                frunkStrut: pickEnum(cfg, "frunkStrut", "frunk_strut") ?? "",
                emaId: primaryEmaId ?? "",
                countryCode: pickString(cfg, "countryCode", "country_code") ?? "US"
            ),
            range: VehicleRange(
                estimatedRangeKm: estimatedRangeKm,
                estimatedRangeMi: estimatedRangeMi,
                epaRangeKm: epaRangeKm,
                epaRangeMi: epaRangeMi,
                unavailableRangeKm: unavailableRangeKm,
                unavailableRangeMi: unavailableRangeMi,
                fullEstimatedRangeMi: fullEstimatedRangeMi,
                fullEpaRangeMi: fullEpaRangeMi,
                impliedMiPerKwh: impliedMiPerKwh
            ),
            battery: VehicleBattery(
                chargePercent: chargePercent.map { floor($0 * 100.0) / 100.0 },
                kwhr: kwhr,
                capacityKwhr: capacityKwhr,
                healthLevel: bmsSentinel ? nil : clampPct(pickDouble(bat, "batteryHealthLevel", "battery_health_level"), min: 0, max: 100),
                healthWarning: pickEnum(bat, "batteryHealth", "battery_health"),
                lowChargeWarning: pickEnum(bat, "lowChargeLevel", "low_charge_level"),
                criticalChargeWarning: pickEnum(bat, "criticalChargeLevel", "critical_charge_level"),
                unavailableChargePercent: bmsSentinel ? nil : clampPct(pickDouble(bat, "unavailableChargePercent", "unavailable_charge_percent"), min: 0, max: 100),
                preconditioningStatus: pickEnum(bat, "batteryPreconStatus", "preconditioning_status", "preconditioningStatus"),
                preconditioningTimeRemaining: preconTimeRemaining,
                cellType: pickEnum(bat, "batteryCellType", "battery_cell_type"),
                packType: pickEnum(bat, "batteryPackType", "battery_pack_type"),
                maxCellTemp: maxCellTemp,
                minCellTemp: minCellTemp,
                coldBattery: coldBattery,
                bmuVersion: bmuVersion
            ),
            charging: VehicleCharging(
                state: pickEnum(chg, "chargeState", "charge_state"),
                energyType: pickEnum(chg, "energyType", "energy_type"),
                sessionMi: validRange(pickDouble(chg, "chargeSessionMi", "charge_session_mi"), min: 0, max: 1000),
                sessionKwh: validRange(pickDouble(chg, "chargeSessionKwh", "charge_session_kwh"), min: 0, max: 250),
                minutesRemaining: sessionMinutesRemaining,
                limitPercent: limitPercent,
                cableLock: pickEnum(chg, "cableLock", "cable_lock"),
                rateKw: validRange(pickDouble(chg, "chargeRateKwhPrecise", "charge_rate_kwh_precise"), min: 0, max: 500),
                rateMph: validRange(pickDouble(chg, "chargeRateMphPrecise", "charge_rate_mph_precise"), min: 0, max: 2500),
                portPowerKw: validRange(pickDouble(chg, "portPower", "port_power"), min: 0, max: 500),
                scheduledState: pickEnum(chg, "scheduledChargeStatus", "scheduledCharge", "scheduled_charge", "chargeScheduledStatus"),
                activeAcCurrentLimit: validRange(pickDouble(chg, "activeSessionAcCurrentLimit", "active_session_ac_current_limit"), min: 1, max: 100).map { Int($0.rounded()) },
                energyAcCurrentLimit: validRange(pickDouble(chg, "energyAcCurrentLimit", "energy_ac_current_limit"), min: 1, max: 100).map { Int($0.rounded()) },
                requestedAcCurrentLimit: validRange(pickDouble(mobileReq, "acCurrentLimitReq", "ac_current_limit_req"), min: 1, max: 100).map { Int($0.rounded()) },
                eaPncStatus: pickEnum(chg, "eaPncStatus", "ea_pnc_status"),
                dischargeSoeLimit: validRange(pickDouble(chg, "dischargeSoeLimit", "discharge_soe_limit"), min: 0, max: 100)
            ),
            cabin: VehicleCabin(
                interiorTemp: interiorTemp,
                exteriorTemp: exteriorTemp,
                exteriorTempGlitch: exteriorTempGlitch
            ),
            hvac: VehicleHVAC(
                power: pickEnum(hvac, "powerMode", "power", "hvacPower"),
                defrost: pickEnum(hvac, "defrost"),
                preconditionStatus: pickEnum(hvac, "preconditionStatus", "precondition_status"),
                keepClimateStatus: pickEnum(hvac, "keepClimateStatus", "keep_climate_status"),
                keepClimateCondition: pickEnum(hvac, "keepClimateCondition", "keep_climate_condition"),
                maxAcStatus: pickEnum(hvac, "maxAcStatus", "max_ac_status"),
                setTemp: normalizeTempC(setTempRaw),
                syncSet: pickEnum(hvac, "syncSet", "sync_set"),
                rearWindowHeating: pickEnum(hvac, "rearWindowHeatingStatus", "rear_window_heating_status"),
                hvacLimited: pickEnum(hvac, "hvacLimited", "hvac_limited"),
                steeringHeater: pickEnum(hvac, "steeringHeaterStatus", "frontLeftHeatedSteeringWheelStatus", "steering_heater", "steeringHeater"),
                steeringHeaterLevel: pickEnum(hvac, "steeringHeaterLevelStatus", "steeringWheelHeaterLevel", "steering_wheel_heater_level", "steeringHeaterLevel", "steering_heater_level"),
                creatureComfort: pickEnum(hvac, "creatureComfortMode", "creature_comfort_mode"),
                seats: VehicleSeatClimate(
                    driverHeatBack: pickEnum(seatClimate, "drvrHeatBackrestZone1", "driverHeatBackrestZone1", "driver_heat_backrest_zone1"),
                    driverHeatCushion: pickEnum(seatClimate, "drvrHeatCushionZone2", "driverHeatCushionZone2", "driver_heat_cushion_zone2"),
                    driverVentBack: pickEnum(seatClimate, "drvrVentBackrest", "driverVentBackrest", "driver_vent_backrest"),
                    driverVentCushion: pickEnum(seatClimate, "drvrVentCushion", "driverVentCushion", "driver_vent_cushion"),
                    passengerHeatBack: pickEnum(seatClimate, "frntPsngrHeatBackrestZone1", "psngrHeatBackrestZone1", "frontPassengerHeatBackrestZone1", "front_passenger_heat_backrest_zone1"),
                    passengerHeatCushion: pickEnum(seatClimate, "frntPsngrHeatCushionZone2", "psngrHeatCushionZone2", "frontPassengerHeatCushionZone2", "front_passenger_heat_cushion_zone2"),
                    passengerVentBack: pickEnum(seatClimate, "frntPsngrVentBackrest", "psngrVentBackrest", "frontPassengerVentBackrest", "front_passenger_vent_backrest"),
                    passengerVentCushion: pickEnum(seatClimate, "frntPsngrVentCushion", "psngrVentCushion", "frontPassengerVentCushion", "front_passenger_vent_cushion"),
                    rearLeftHeat: pickEnum(seatClimate, "rearPsngrHeatLeft", "rearPassengerHeatLeft", "rear_passenger_heat_left"),
                    rearCenterHeat: pickEnum(seatClimate, "rearPsngrHeatCenter", "rearPassengerHeatCenter", "rear_passenger_heat_center"),
                    rearRightHeat: pickEnum(seatClimate, "rearPsngrHeatRight", "rearPassengerHeatRight", "rear_passenger_heat_right")
                )
            ),
            body: VehicleBody(
                doorLocks: pickEnum(body, "doorLocks", "door_locks"),
                frontCargo: pickEnum(body, "frontCargo", "front_cargo"),
                rearCargo: pickEnum(body, "rearCargo", "rear_cargo"),
                frontLeftDoor: pickEnum(body, "frontLeftDoor", "front_left_door"),
                frontRightDoor: pickEnum(body, "frontRightDoor", "front_right_door"),
                rearLeftDoor: pickEnum(body, "rearLeftDoor", "rear_left_door"),
                rearRightDoor: pickEnum(body, "rearRightDoor", "rear_right_door"),
                chargePort: pickEnum(body, "chargePortState", "charge_port", "chargePort"),
                walkawayLock: pickEnum(body, "walkawayLockSts", "walkaway_lock", "walkawayLock"),
                keyfobBattery: pickEnum(body, "keyfobBatteryStatus", "keyfob_battery_status"),
                allWindows: pickEnum(body, "allWindowPosition", "all_window_position", "allWindowsPosition", "all_windows_position"),
                windows: VehicleWindows(
                    leftFront: pickEnum(windows, "leftFront", "left_front"),
                    leftRear: pickEnum(windows, "leftRear", "left_rear"),
                    rightFront: pickEnum(windows, "rightFront", "right_front"),
                    rightRear: pickEnum(windows, "rightRear", "right_rear")
                ),
                mirrorFold: pickEnum(body, "mirrorFoldState", "mirror_fold_state", "frontLeftMirrorFoldState", "front_left_mirror_fold_state"),
                rideHeight: pickEnum(body, "rideHeightStatus", "ride_height_status", "rideHeight"),
                airSuspensionLevel: pickEnum(body, "airSuspensionLevelStatus", "air_suspension_level_status")
            ),
            chassis: VehicleChassis(
                odometerKm: odometerKm,
                odometerMi: odometerMi,
                softwareVersion: pickString(chassis, "softwareVersion", "software_version") ?? "",
                headlights: pickEnum(chassis, "headlightState", "headlights"),
                speed: pickDouble(chassis, "speed"),
                tires: VehicleTires(
                    fl: TireReading(
                        pressure: normalizeTireBar(pickDouble(chassis, "frontLeftTirePressBar", "front_left_tire_pressure_bar", "frontLeftTirePressureBar")),
                        hardWarn: pickEnum(chassis, "hardWarnLeftFront", "hard_warn_left_front"),
                        softWarn: pickEnum(chassis, "softWarnLeftFront", "soft_warn_left_front")
                    ),
                    fr: TireReading(
                        pressure: normalizeTireBar(pickDouble(chassis, "frontRightTirePressBar", "front_right_tire_pressure_bar", "frontRightTirePressureBar")),
                        hardWarn: pickEnum(chassis, "hardWarnRightFront", "hard_warn_right_front"),
                        softWarn: pickEnum(chassis, "softWarnRightFront", "soft_warn_right_front")
                    ),
                    rl: TireReading(
                        pressure: normalizeTireBar(pickDouble(chassis, "rearLeftTirePressBar", "rear_left_tire_pressure_bar", "rearLeftTirePressureBar")),
                        hardWarn: pickEnum(chassis, "hardWarnLeftRear", "hard_warn_left_rear"),
                        softWarn: pickEnum(chassis, "softWarnLeftRear", "soft_warn_left_rear")
                    ),
                    rr: TireReading(
                        pressure: normalizeTireBar(pickDouble(chassis, "rearRightTirePressBar", "rear_right_tire_pressure_bar", "rearRightTirePressureBar")),
                        hardWarn: pickEnum(chassis, "hardWarnRightRear", "hard_warn_right_rear"),
                        softWarn: pickEnum(chassis, "softWarnRightRear", "soft_warn_right_rear")
                    )
                )
            ),
            gps: VehicleGPS(
                latitude: pickDouble(gpsLoc, "latitude"),
                longitude: pickDouble(gpsLoc, "longitude"),
                elevationM: pickDouble(gps, "elevation"),
                heading: pickDouble(gps, "headingPrecise", "heading_precise"),
                positionTime: pickDouble(gps, "positionTime", "positiontime", "position_time")
            ),
            sentry: VehicleSentry(
                enablement: pickEnum(sentry, "enablementState", "enablement_state"),
                threatLevel: pickEnum(sentry, "threatLevel", "threat_level"),
                usbDriveStatus: pickEnum(sentry, "usbDriveStatus", "usb_drive_status"),
                enhancedDeterrence: pickEnum(sentry, "enhancedDeterrenceState", "enhanced_deterrence_state"),
                rangeCostPerDay: pickDouble(sentry, "rangeCostPerDay", "range_cost_per_day"),
                remoteAlarm: pickEnum(sentry, "remoteAlarmState", "remote_alarm_state"),
                isActive: (sentryActive["isActive"] as? Bool) ?? (sentryActive["is_active"] as? Bool) ?? false,
                inactiveReasons: inactiveReasons
            ),
            softwareUpdate: VehicleSoftwareUpdate(
                versionAvailable: pickString(sw, "versionAvailable", "version_available") ?? "",
                installDurationMinutes: pickDouble(sw, "installDurationMinutes", "install_duration_minutes"),
                percentComplete: pickDouble(sw, "percentComplete", "percent_complete"),
                state: pickEnum(sw, "updateState", "state"),
                availability: pickEnum(sw, "updateAvailable", "update_available"),
                downloadStatus: pickEnum(sw, "downloadStatus", "download_status"),
                scheduledStartTimeSec: pickDouble(sw, "scheduledStartTimeSec", "scheduled_start_time_sec")
            ),
            system: VehicleSystem(
                powerState: pickEnum(st, "powerState", "power"),
                gearPosition: pickEnum(st, "gearPosition", "gear_position"),
                driveMode: pickEnum(st, "driveMode", "drive_mode"),
                alarmStatus: pickEnum(alarm, "alarmStatus", "status"),
                alarmMode: pickEnum(alarm, "alarmMode", "mode"),
                cloudConnection: pickEnum(st, "cloudConnectionState", "cloudConnection", "cloud_connection"),
                keylessDriving: pickEnum(st, "keylessDrivingState", "keylessDriving", "keyless_driving"),
                lowPowerMode: pickEnum(st, "lowPowerModeStatus", "low_power_mode_status"),
                lteStatus: pickEnum(tcuNet, "lteStatus", "lte_status"),
                lteType: pickEnum(tcuNet, "lteType", "lte_type"),
                tcuSoftwareVersion: pickString(tcu, "softwareVersion", "software_version") ?? "",
                lastUpdatedMs: pickDouble(st, "lastUpdatedMs", "last_updated_ms")
            )
        )
    }

    // MARK: Private Normalization Helpers

    private static func pickDict(_ obj: [String: Any], _ keys: String...) -> [String: Any]? {
        for k in keys {
            if let d = obj[k] as? [String: Any] { return d }
        }
        return nil
    }

    private static func pickString(_ obj: [String: Any], _ keys: String...) -> String? {
        for k in keys {
            if let s = obj[k] as? String { return s }
        }
        return nil
    }

    private static func pickEnum(_ obj: [String: Any], _ keys: String...) -> String? {
        for k in keys {
            guard let val = obj[k], !(val is NSNull) else { continue }
            if let s = val as? String { return s }
            if let n = val as? NSNumber { return n.stringValue }
        }
        return nil
    }

    private static func pickDouble(_ obj: [String: Any], _ keys: String...) -> Double? {
        for k in keys {
            guard let val = obj[k], !(val is NSNull) else { continue }
            if let d = val as? Double, d.isFinite { return d }
            if let i = val as? Int { return Double(i) }
            if let n = val as? NSNumber {
                let d = n.doubleValue
                if d.isFinite { return d }
            }
            if let s = val as? String, !s.isEmpty, let d = Double(s), d.isFinite { return d }
        }
        return nil
    }

    private static func pickInt(_ obj: [String: Any], _ keys: String...) -> Int? {
        pickDouble(obj, keys.first ?? "").map { Int($0) }
            ?? keys.lazy.compactMap { k -> Int? in
                guard let val = obj[k], !(val is NSNull) else { return nil }
                if let i = val as? Int { return i }
                if let n = val as? NSNumber { return n.intValue }
                if let s = val as? String, let i = Int(s) { return i }
                return nil
            }.first
    }

    private static func validRange(_ val: Double?, min: Double, max: Double) -> Double? {
        guard let val, val.isFinite, val >= min, val <= max else { return nil }
        return val
    }

    private static func clampPct(_ val: Double?, min: Double = 0, max: Double = 100) -> Double? {
        guard let val, val.isFinite, val >= min - 0.5, val <= max + 0.5 else { return nil }
        return Swift.min(max, Swift.max(min, val))
    }

    private static func roundTo(_ val: Double, decimals: Int) -> Double {
        let p = pow(10.0, Double(decimals))
        return (val * p).rounded() / p
    }

    private static func normalizeTireBar(_ val: Double?) -> LucidPressure? {
        guard let n = val, n > 0, n < tirePressureMaxBar else { return nil }
        return LucidPressure(
            bar: roundTo(n, decimals: 2),
            psi: roundTo(n * barToPsi, decimals: 1)
        )
    }

    private static func normalizeTempC(_ val: Double?) -> LucidTemp? {
        guard let n = val, n >= -50, n <= 85 else { return nil }
        return LucidTemp(
            c: roundTo(n, decimals: 1),
            f: roundTo(n * 9.0 / 5.0 + 32.0, decimals: 1)
        )
    }

    /// Recursively locates `rangeProjection` / `range_projection` anywhere in the raw vehicle dictionary.
    private static func findRangeProjection(_ node: Any, depth: Int = 0) -> [String: Any]? {
        guard depth <= 8 else { return nil }
        if let arr = node as? [Any] {
            for item in arr {
                if let found = findRangeProjection(item, depth: depth + 1) { return found }
            }
            return nil
        }
        guard let dict = node as? [String: Any] else { return nil }
        for (k, v) in dict {
            let lk = k.lowercased()
            if (lk == "rangeprojection" || lk == "range_projection"), let sub = v as? [String: Any] {
                return sub
            }
        }
        for v in dict.values {
            if let found = findRangeProjection(v, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func findEstimatedRangeKm(_ node: Any, depth: Int = 0) -> Double? {
        guard depth <= 8 else { return nil }
        if let arr = node as? [Any] {
            for item in arr {
                if let found = findEstimatedRangeKm(item, depth: depth + 1) { return found }
            }
            return nil
        }
        guard let dict = node as? [String: Any] else { return nil }
        for (k, v) in dict {
            let lk = k.lowercased()
            if lk == "estimatedrange" || lk == "estimated_range" {
                if let n = v as? NSNumber, n.doubleValue.isFinite { return n.doubleValue }
                if let s = v as? String, let d = Double(s), d.isFinite { return d }
            }
        }
        for v in dict.values {
            if let found = findEstimatedRangeKm(v, depth: depth + 1) { return found }
        }
        return nil
    }
}
