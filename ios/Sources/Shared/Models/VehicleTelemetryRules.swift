import Foundation

// MARK: - Climate Direction & Trusted Closures

public enum ClimateDirection: String, Codable, Sendable {
    case heating
    case cooling
    case on

    public var displayWord: String {
        switch self {
        case .heating: return "Heating"
        case .cooling: return "Cooling"
        case .on: return "On"
        }
    }

    public var symbolName: String {
        switch self {
        case .heating: return "flame.fill"
        case .cooling: return "snowflake"
        case .on: return "fan.fill"
        }
    }
}

public struct TrustedClosures: Codable, Hashable, Sendable {
    public var chargePort: String
    public var frontCargo: String
    public var rearCargo: String
    public var chargePortReliable: Bool
    public var cargoReliable: Bool

    public var isChargePortOpen: Bool { VehicleTelemetryRules.isOpenClosure(chargePort) }
    public var isFrunkOpen: Bool { VehicleTelemetryRules.isOpenClosure(frontCargo) }
    public var isTrunkOpen: Bool { VehicleTelemetryRules.isOpenClosure(rearCargo) }
}

// MARK: - Core Telemetry & UX Rules (1:1 parity with NoahRic/lucid)

public enum VehicleTelemetryRules {
    public static let kmToMi: Double = 0.6213711922
    public static let coldBatteryTempC: Double = 4.5
    public static let coldUnavailableRangeThresholdKm: Double = 1.0

    /// Exact unrounded Celsius for 72°F: (72 - 32) * 5 / 9 = 22.22222222222222...
    public static let defaultClimateTempC: Double = (72.0 - 32.0) * 5.0 / 9.0

    /// Convert whole Fahrenheit target to exact unrounded Celsius for Lucid's SetCabinTemperature RPC.
    public static func fahrenheitToExactCelsius(_ fahrenheit: Double) -> Double {
        (fahrenheit - 32.0) * 5.0 / 9.0
    }

    public static func celsiusToFahrenheit(_ celsius: Double) -> Double {
        celsius * 9.0 / 5.0 + 32.0
    }

    // MARK: Floor SoC Percentage

    /// Always floor SoC percentage (matches Math.floor in PWA/widget and Lucid cluster display).
    public static func flooredSoC(_ vehicle: LucidVehicle) -> Int? {
        guard let pct = vehicle.battery.chargePercent, pct.isFinite else { return nil }
        return max(0, min(100, Int(floor(pct))))
    }

    // MARK: Charge-Limit Tick Visibility

    /// Only show the charge-limit tick on the SoC bar when the API reports a real cap strictly below 100%.
    public static func visibleChargeLimitPercent(_ vehicle: LucidVehicle) -> Int? {
        guard let limit = vehicle.charging.limitPercent, limit >= 50, limit < 100 else {
            return nil
        }
        return limit
    }

    // MARK: Cold-Battery Snowflake Indicator

    /// True when battery is cold-soaked: min cell temp <= 4.5°C, or unavailable range >= 1.0 km
    /// (when cell temp is unknown or <= 15°C), or server-flagged `coldBattery`, or exterior <= 4.5°C when cell temp is unknown.
    public static func isColdBattery(_ vehicle: LucidVehicle) -> Bool {
        if vehicle.battery.coldBattery == true {
            return true
        }
        let unavailKm = vehicle.range.unavailableRangeKm
        let hasColdUnavail = (unavailKm ?? 0) >= coldUnavailableRangeThresholdKm

        if let minC = vehicle.battery.minCellTemp?.c {
            return minC <= coldBatteryTempC || (hasColdUnavail && minC <= 15.0)
        }
        if hasColdUnavail {
            return true
        }
        if vehicle.cabin.exteriorTempGlitch != true, let extC = vehicle.cabin.exteriorTemp?.c {
            return extC <= coldBatteryTempC
        }
        return false
    }

    /// Fraction (0...100) of the SoC bar representing cold-locked unavailable range for icy-blue segment styling.
    public static func coldUnavailableBarPercent(_ vehicle: LucidVehicle) -> Double {
        guard isColdBattery(vehicle),
              let unavailKm = vehicle.range.unavailableRangeKm,
              unavailKm >= coldUnavailableRangeThresholdKm,
              let soc = flooredSoC(vehicle), soc > 0,
              let epaKm = vehicle.range.epaRangeKm, epaKm > 0 else {
            return 0
        }
        let socDouble = Double(soc)
        return min(socDouble, (unavailKm / (epaKm + unavailKm)) * socDouble)
    }

    // MARK: Enum State Parsers

    public static func isCharging(_ vehicle: LucidVehicle) -> Bool {
        guard isChargingState(vehicle.charging.state) else { return false }
        // If Gravity has already hit its charge limit with 0 kW & 0 min remaining,
        // treat the active session as finished rather than stuck charging at 0 kW.
        if let soc = flooredSoC(vehicle),
           let limit = vehicle.charging.limitPercent,
           limit >= 50,
           soc >= limit,
           (vehicle.charging.rateKw ?? 0) < 0.2,
           (vehicle.charging.minutesRemaining ?? 0) <= 0 {
            return false
        }
        return true
    }

    public static func isChargingState(_ raw: String?) -> Bool {
        let s = (raw ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "8" || s == "CHARGING" || s == "CHARGE_STATE_CHARGING"
    }

    public static func isChargeCompleteState(_ raw: String?) -> Bool {
        let s = (raw ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "9" || s == "CHARGING_END_OK" || s == "CHARGE_STATE_CHARGING_END_OK"
    }

    public static func isChargeComplete(_ vehicle: LucidVehicle) -> Bool {
        if isChargeCompleteState(vehicle.charging.state) {
            return true
        }
        if isChargingState(vehicle.charging.state),
           let soc = flooredSoC(vehicle),
           let limit = vehicle.charging.limitPercent,
           limit >= 50,
           soc >= limit,
           (vehicle.charging.rateKw ?? 0) < 0.2,
           (vehicle.charging.minutesRemaining ?? 0) <= 0 {
            return true
        }
        return false
    }

    public static func isDCFastCharging(_ vehicle: LucidVehicle) -> Bool {
        guard isCharging(vehicle) else { return false }
        let e = (vehicle.charging.energyType ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if e == "2" || e == "DC" || e == "ENERGY_TYPE_DC" {
            return true
        }
        if let kw = vehicle.charging.rateKw, kw >= 25.0 {
            return true
        }
        return false
    }

    public static func isUnplugged(_ vehicle: LucidVehicle) -> Bool {
        let s = (vehicle.charging.state ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty || s == "0" || s == "1" || s == "NOT_CONNECTED" || s == "CHARGE_STATE_NOT_CONNECTED" || s == "UNKNOWN" || s == "CHARGE_STATE_UNKNOWN"
    }

    public static func isClimateActive(_ vehicle: LucidVehicle) -> Bool {
        if isActiveHVAC(vehicle.hvac.power) { return true }
        let precon = (vehicle.hvac.preconditionStatus ?? "").uppercased()
        if precon.contains("STILL_ACTIVE") || precon == "1" { return true }
        let keep = (vehicle.hvac.keepClimateStatus ?? "").uppercased()
        if keep.contains("ENABLED") || keep.contains("PET_MODE_ON") || keep == "2" || keep == "4" { return true }
        if isEnumOn(vehicle.hvac.maxAcStatus) || vehicle.hvac.maxAcStatus == "2" { return true }
        if isEnumOn(vehicle.hvac.defrost) || vehicle.hvac.defrost == "1" { return true }
        return false
    }

    /// True only for parked remote climate sessions (Precondition, Keep Temp, Pet Mode, Defrost, Max A/C),
    /// excluding routine in-cabin driving `HVAC_ON`.
    public static func isRemoteClimateActive(_ vehicle: LucidVehicle) -> Bool {
        if isDriving(vehicle) { return false }
        let pwr = (vehicle.hvac.power ?? "").uppercased()
        if ["3", "5", "6", "7"].contains(pwr)
            || pwr.contains("PRECONDITION")
            || pwr.contains("KEEP")
            || pwr.contains("RESIDUAL")
            || pwr.contains("HEATSTROKE") {
            return true
        }
        let precon = (vehicle.hvac.preconditionStatus ?? "").uppercased()
        if precon.contains("STILL_ACTIVE") || precon == "1" { return true }
        let keep = (vehicle.hvac.keepClimateStatus ?? "").uppercased()
        if keep.contains("ENABLED") || keep.contains("PET_MODE_ON") || keep == "2" || keep == "4" { return true }
        if isEnumOn(vehicle.hvac.maxAcStatus) || vehicle.hvac.maxAcStatus == "2" { return true }
        if isEnumOn(vehicle.hvac.defrost) || vehicle.hvac.defrost == "1" { return true }
        return false
    }

    /// True when the vehicle is actively driving or out of Park.
    public static func isDriving(_ vehicle: LucidVehicle) -> Bool {
        let pwr = (vehicle.system.powerState ?? "").uppercased()
        if pwr.contains("DRIVE") || pwr == "4" { return true }
        let gear = (vehicle.system.gearPosition ?? "").uppercased()
        if gear.contains("DRIVE") || gear.contains("REVERSE") || gear.contains("NEUTRAL")
            || gear == "2" || gear == "3" || gear == "4" {
            return true
        }
        if let speed = vehicle.chassis.speed, speed > 0.5 {
            return true
        }
        return false
    }

    public static func isActiveHVAC(_ raw: String?) -> Bool {
        let s = (raw ?? "").uppercased()
        return ["1", "3", "5", "6", "7"].contains(s)
            || s.contains("ON")
            || s.contains("PRECONDITION")
            || s.contains("KEEP")
            || s.contains("RESIDUAL")
    }

    public static func isLocked(_ vehicle: LucidVehicle) -> Bool {
        isLockedState(vehicle.body.doorLocks)
    }

    public static func isLockedState(_ raw: String?) -> Bool {
        let s = (raw ?? "").uppercased()
        return s == "2" || (s.contains("LOCKED") && !s.contains("UNLOCKED"))
    }

    // MARK: Halo Secure (Shock / Tilt / Intrusion Anti-Theft Alarm)

    public enum HaloSecureMode: String, Equatable, Sendable {
        case off
        case soundAndNotification
        case notificationOnly
    }

    public static func haloSecureMode(_ vehicle: LucidVehicle) -> HaloSecureMode {
        let mode = (vehicle.system.alarmMode ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if mode == "2" || mode == "ALARM_ON" || mode == "ALARM_MODE_ON" || mode == "ON" {
            return .soundAndNotification
        }
        if mode == "3" || mode == "ALARM_SILENT" || mode == "ALARM_MODE_SILENT" || mode == "SILENT" {
            return .notificationOnly
        }
        if mode == "1" || mode == "ALARM_OFF" || mode == "ALARM_MODE_OFF" || mode == "OFF" {
            return .off
        }
        return isHaloSecureArmed(vehicle) ? .soundAndNotification : .off
    }

    public static func isHaloSecureEnabled(_ vehicle: LucidVehicle) -> Bool {
        haloSecureMode(vehicle) != .off
    }

    public static func isHaloSecureArmed(_ vehicle: LucidVehicle) -> Bool {
        let st = (vehicle.system.alarmStatus ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return st == "2" || st == "ARMED" || st == "ALARM_ARMED" || st == "ALARM_STATUS_ARMED"
            || st.contains("PRE_ALARM") || st.contains("TILT") || st.contains("SHOCK") || st.contains("INTRUSION")
    }

    public static func haloSecureSummaryLabel(_ vehicle: LucidVehicle) -> String {
        switch haloSecureMode(vehicle) {
        case .off:
            return "Halo Off"
        case .notificationOnly:
            return isHaloSecureArmed(vehicle) ? "Halo Armed (Silent)" : "Halo Silent"
        case .soundAndNotification:
            return isHaloSecureArmed(vehicle) ? "Halo Armed" : "Halo On"
        }
    }

    /// True only if the vehicle actually populates camera Sentry telemetry (non-IDLE).
    /// On Gravity, `sentryState` reports `ENABLEMENT_STATE_IDLE` / `SENTRY_STATE_IDLE` across all fields.
    public static func isSentrySupported(_ vehicle: LucidVehicle) -> Bool {
        if vehicle.sentry.isActive == true { return true }
        let en = (vehicle.sentry.enablement ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if en.isEmpty || en == "0" || en == "3" || en.contains("UNKNOWN") || en.contains("IDLE") {
            return false
        }
        return true
    }

    public static func isKeylessActive(_ vehicle: LucidVehicle) -> Bool {
        let raw = vehicle.system.keylessDriving
        return isEnumOn(raw) || raw == "1"
    }

    public static func isOpenClosure(_ raw: String?) -> Bool {
        let s = (raw ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s == "1" || s == "3" { return true }
        return s == "OPEN" || s == "AJAR" || s.hasSuffix("_OPEN") || s.hasSuffix("_AJAR")
    }

    public static func isEnumOn(_ raw: String?) -> Bool {
        let s = (raw ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return false }
        let offSuffixes = ["OFF", "DISABLED", "UNAVAILABLE", "INACTIVE", "UNKNOWN", "IDLE"]
        for suffix in offSuffixes {
            if s == suffix || s.hasSuffix("_\(suffix)") { return false }
        }
        let onSuffixes = ["ON", "ENABLED", "ACTIVE"]
        for suffix in onSuffixes {
            if s == suffix || s.hasSuffix("_\(suffix)") { return true }
        }
        return s == "TRUE"
    }

    // MARK: Sleep & Wake Rules

    /// True when Gravity is in a true deep-sleep power state (`SLEEP`, `SLEEP_UPDATE`, `12`, `13`).
    /// Excludes `POWER_STATE_MONITOR` (11), which is Gravity's live awake-while-parked state when
    /// woken unplugged or running remote cabin preconditioning, as well as charging states (`SLEEP_CHARGE`, `LIVE_CHARGE`).
    public static func isDeepSleepPowerState(_ powerState: String?) -> Bool {
        let s = (powerState ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s.contains("SLEEP_CHARGE") || s.contains("LIVE_CHARGE") {
            return false
        }
        switch s {
        case "SLEEP", "POWER_STATE_SLEEP", "1",
             "SLEEP_UPDATE", "POWER_STATE_SLEEP_UPDATE", "8",
             "12", "POWER_STATE_12",
             "13", "POWER_STATE_13":
            return true
        default:
            return false
        }
    }

    /// True when Gravity is in an idle sleep / low-power monitor state (`SLEEP`, `MONITOR` / 11, power states 12/13, etc.)
    /// where unplugged closure sensors may report phantom-open readings.
    /// Excludes active charging states (`SLEEP_CHARGE`, `LIVE_CHARGE`).
    public static func isIdleSleepPowerState(_ powerState: String?) -> Bool {
        if isDeepSleepPowerState(powerState) { return true }
        let s = (powerState ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "MONITOR" || s == "POWER_STATE_MONITOR" || s == "11"
    }

    /// Skip `WakeupVehicle` (`autoWake = false`) when the car is already awake (including live `MONITOR`)
    /// and telemetry is fresh (< 3 min).
    public static func shouldAutoWake(
        for vehicle: LucidVehicle,
        command: String,
        autoWakePref: Bool,
        now: Date = Date()
    ) -> Bool {
        guard autoWakePref, command != "wakeup" else { return false }
        let pwr = (vehicle.system.powerState ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if pwr.isEmpty { return true }
        if isDeepSleepPowerState(pwr) { return true }
        let updatedMs = vehicle.system.lastUpdatedMs ?? 0
        let nowMs = now.timeIntervalSince1970 * 1000.0
        let isStale = updatedMs <= 0 || (nowMs - updatedMs) > 180_000
        return isStale
    }

    /// Conservative guard for foreground `wakeOnOpen`: only wakes when Gravity is in true deep sleep,
    /// not actively preconditioning or charging, telemetry is stale (> 90s), and outside the 3-min cooldown.
    public static func shouldWakeOnOpen(
        for vehicle: LucidVehicle,
        wakeOnOpenPref: Bool,
        lastWakeDate: Date?,
        now: Date = Date()
    ) -> Bool {
        guard wakeOnOpenPref else { return false }
        if isClimateActive(vehicle) || isCharging(vehicle) { return false }
        guard isDeepSleepPowerState(vehicle.system.powerState) else { return false }
        if let lastWake = lastWakeDate, now.timeIntervalSince(lastWake) < 180 {
            return false
        }
        let updatedMs = vehicle.system.lastUpdatedMs ?? 0
        let nowMs = now.timeIntervalSince1970 * 1000.0
        return updatedMs <= 0 || (nowMs - updatedMs) > 90_000
    }

    // MARK: Phantom-Open Closure Filter

    public static func isCablePluggedIn(_ vehicle: LucidVehicle) -> Bool {
        if isCharging(vehicle) { return true }
        let cs = (vehicle.charging.state ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let disconnected = cs.isEmpty || cs == "0" || cs == "1"
            || cs == "UNKNOWN" || cs.hasSuffix("_UNKNOWN")
            || cs == "NOT_CONNECTED" || cs.hasSuffix("_NOT_CONNECTED")
            || cs == "DISCONNECTED" || cs.hasSuffix("_DISCONNECTED")
        if !disconnected { return true }
        let lock = (vehicle.charging.cableLock ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return lock == "2" || lock == "LOCKED" || lock.hasSuffix("_LOCKED")
    }

    /// Filter Gravity's asleep and mid-wake phantom-open charge port / frunk / trunk telemetry
    /// (`SLEEP`, `MONITOR`/11, power states 12/13, `bmsSentinel == true`, and 15s post-wake settle window while unplugged).
    /// Returns the trusted closure states AND an optional updated snapshot to persist when reliable.
    public static func resolveTrustedClosures(
        for vehicle: LucidVehicle,
        previousTrusted: TrustedClosures?,
        isDemo: Bool = false,
        lastWakeDate: Date? = nil,
        now: Date = Date()
    ) -> (resolved: TrustedClosures, updatedCache: TrustedClosures?) {
        let rawPort = vehicle.body.chargePort ?? "CLOSED"
        let rawFrunk = vehicle.body.frontCargo ?? "CLOSED"
        let rawTrunk = vehicle.body.rearCargo ?? "CLOSED"

        if isDemo {
            let demoClosures = TrustedClosures(
                chargePort: rawPort,
                frontCargo: rawFrunk,
                rearCargo: rawTrunk,
                chargePortReliable: true,
                cargoReliable: true
            )
            return (demoClosures, nil)
        }

        let asleep = isIdleSleepPowerState(vehicle.system.powerState)
        let deepSleep = isDeepSleepPowerState(vehicle.system.powerState)
        let sentinel = vehicle.bmsSentinel == true
        let pluggedIn = isCablePluggedIn(vehicle)
        let inWakeSettleWindow = lastWakeDate.map { now.timeIntervalSince($0) >= 0 && now.timeIntervalSince($0) < 15.0 } ?? false

        let isUnknownClosure: (String?) -> Bool = { raw in
            let s = (raw ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty || s == "0" || s.contains("UNKNOWN")
        }

        // Charge port reports phantom OPEN in SLEEP, MONITOR (11), 12/13, bmsSentinel, and 15s post-wake while unplugged.
        // Frunk/trunk report real CLOSED -> AJAR -> OPEN transitions in MONITOR, so only suppress them in deep sleep or sentinel.
        let chargePortReliable = (!asleep && !sentinel && !inWakeSettleWindow) || pluggedIn
        let cargoReliable = !deepSleep && !sentinel

        let chargePort = (chargePortReliable && !isUnknownClosure(vehicle.body.chargePort))
            ? rawPort
            : (previousTrusted?.chargePort ?? "CLOSED")
        let frontCargo = (cargoReliable && !isUnknownClosure(vehicle.body.frontCargo))
            ? rawFrunk
            : (previousTrusted?.frontCargo ?? "CLOSED")
        let rearCargo = (cargoReliable && !isUnknownClosure(vehicle.body.rearCargo))
            ? rawTrunk
            : (previousTrusted?.rearCargo ?? "CLOSED")

        if (!chargePortReliable && isOpenClosure(rawPort) && !isOpenClosure(chargePort))
            || (!cargoReliable && (isOpenClosure(rawFrunk) || isOpenClosure(rawTrunk))) {
            LucidDiagnosticsLog.shared.record(
                category: "closure",
                event: "phantom_open_filtered",
                status: "filtered",
                details: [
                    "powerState": vehicle.system.powerState ?? "nil",
                    "bmsSentinel": String(sentinel),
                    "wakeSettle": String(inWakeSettleWindow),
                    "pluggedIn": String(pluggedIn),
                    "rawPort": rawPort,
                    "filteredPort": chargePort,
                    "rawFrunk": rawFrunk,
                    "rawTrunk": rawTrunk,
                ]
            )
        }

        let resolved = TrustedClosures(
            chargePort: chargePort,
            frontCargo: frontCargo,
            rearCargo: rearCargo,
            chargePortReliable: chargePortReliable,
            cargoReliable: cargoReliable
        )

        var nextCache = previousTrusted ?? TrustedClosures(
            chargePort: "CLOSED",
            frontCargo: "CLOSED",
            rearCargo: "CLOSED",
            chargePortReliable: false,
            cargoReliable: false
        )
        var changed = false
        if chargePortReliable, let p = vehicle.body.chargePort, !isUnknownClosure(p), nextCache.chargePort != p {
            nextCache.chargePort = p
            nextCache.chargePortReliable = true
            changed = true
        }
        if cargoReliable, let f = vehicle.body.frontCargo, !isUnknownClosure(f), nextCache.frontCargo != f {
            nextCache.frontCargo = f
            nextCache.cargoReliable = true
            changed = true
        }
        if cargoReliable, let r = vehicle.body.rearCargo, !isUnknownClosure(r), nextCache.rearCargo != r {
            nextCache.rearCargo = r
            nextCache.cargoReliable = true
            changed = true
        }

        return (resolved, changed ? nextCache : nil)
    }

    // MARK: Climate Direction (±2°F / ±1.1°C Deadband)

    public static func resolvedTargetTempC(for vehicle: LucidVehicle, preferredTargetC: Double) -> Double {
        if isClimateActive(vehicle), let setC = vehicle.hvac.setTemp?.c {
            return setC
        }
        return preferredTargetC
    }

    /// Computes Heating / Cooling / On with ±2°F (±1.1°C) deadband so near-target temps show "On".
    public static func climateDirection(
        for vehicle: LucidVehicle,
        targetTempC: Double,
        unit: DistanceUnit
    ) -> ClimateDirection {
        guard let inC = vehicle.cabin.interiorTemp?.c else {
            return .on
        }
        let extC: Double? = (vehicle.cabin.exteriorTempGlitch == true) ? nil : vehicle.cabin.exteriorTemp?.c
        switch unit {
        case .miles:
            let inF = celsiusToFahrenheit(inC)
            let targetF = celsiusToFahrenheit(targetTempC)
            let extF = extC.map(celsiusToFahrenheit)
            // Keep ±2°F in the expected direction, but allow up to 4.5°F overshoot on the opposite side
            // (e.g., Gravity heating on a cool morning routinely reaches +2.8°F above target — stay .on instead of showing Cooling)
            let coolDeadbandF: Double = (extF.map { $0 < targetF - 2.0 } ?? false) ? 4.5 : 2.0
            let heatDeadbandF: Double = (extF.map { $0 > targetF + 2.0 } ?? false) ? 4.5 : 2.0
            if inF < targetF - heatDeadbandF - 0.5 { return .heating }
            if inF > targetF + coolDeadbandF + 0.5 { return .cooling }
            return .on
        case .kilometers:
            let coolDeadbandC: Double = (extC.map { $0 < targetTempC - 1.1 } ?? false) ? 2.5 : 1.1
            let heatDeadbandC: Double = (extC.map { $0 > targetTempC + 1.1 } ?? false) ? 2.5 : 1.1
            if inC < targetTempC - heatDeadbandC { return .heating }
            if inC > targetTempC + coolDeadbandC { return .cooling }
            return .on
        }
    }

    // MARK: BMS Sentinel Filtering & Last-Good Merge

    public static func sanitize(_ vehicle: LucidVehicle) -> LucidVehicle {
        var v = vehicle
        let soc = v.battery.chargePercent
        let kwh = v.battery.kwhr
        let cap = v.battery.capacityKwhr

        let badSoc = soc.map { $0 < 0 || $0 > 100 } ?? false
        let badKwh = kwh.map { $0 < 0 || $0 > 220 } ?? false
        let badCap = cap.map { $0 < 70 || $0 > 220 || abs($0 - 65.535) <= 0.05 } ?? false

        if badSoc || badKwh || badCap {
            v.bmsSentinel = true
            if badSoc { v.battery.chargePercent = nil }
            if badSoc || badKwh { v.battery.kwhr = nil }
            if badSoc || badCap { v.battery.capacityKwhr = nil }
            if badSoc {
                if let est = v.range.estimatedRangeKm, est > 1200 {
                    v.range.estimatedRangeKm = nil
                    v.range.estimatedRangeMi = nil
                }
                if let epa = v.range.epaRangeKm, epa > 1200 {
                    v.range.epaRangeKm = nil
                    v.range.epaRangeMi = nil
                }
            }
        }
        return v
    }

    public static func merge(previous: LucidVehicle?, next rawNext: LucidVehicle) -> LucidVehicle {
        let next = sanitize(rawNext)
        guard let rawPrev = previous else { return next }
        let prev = sanitize(rawPrev)
        guard prev.vehicleId == next.vehicleId else { return next }

        var merged = next
        if next.bmsSentinel == true || next.battery.chargePercent == nil {
            merged.battery.chargePercent = next.battery.chargePercent ?? prev.battery.chargePercent
            merged.battery.kwhr = next.battery.kwhr ?? prev.battery.kwhr
            merged.battery.capacityKwhr = next.battery.capacityKwhr ?? prev.battery.capacityKwhr
            merged.battery.healthLevel = next.battery.healthLevel ?? prev.battery.healthLevel
            merged.battery.unavailableChargePercent = next.battery.unavailableChargePercent ?? prev.battery.unavailableChargePercent
            merged.battery.minCellTemp = next.battery.minCellTemp ?? prev.battery.minCellTemp
            merged.battery.maxCellTemp = next.battery.maxCellTemp ?? prev.battery.maxCellTemp
            merged.battery.coldBattery = next.battery.coldBattery ?? prev.battery.coldBattery

            merged.range.estimatedRangeKm = next.range.estimatedRangeKm ?? prev.range.estimatedRangeKm
            merged.range.estimatedRangeMi = next.range.estimatedRangeMi ?? prev.range.estimatedRangeMi
            merged.range.epaRangeKm = next.range.epaRangeKm ?? prev.range.epaRangeKm
            merged.range.epaRangeMi = next.range.epaRangeMi ?? prev.range.epaRangeMi
            merged.range.unavailableRangeKm = next.range.unavailableRangeKm ?? prev.range.unavailableRangeKm
            merged.range.unavailableRangeMi = next.range.unavailableRangeMi ?? prev.range.unavailableRangeMi
            merged.range.fullEstimatedRangeMi = next.range.fullEstimatedRangeMi ?? prev.range.fullEstimatedRangeMi
            merged.range.fullEpaRangeMi = next.range.fullEpaRangeMi ?? prev.range.fullEpaRangeMi
            merged.range.impliedMiPerKwh = next.range.impliedMiPerKwh ?? prev.range.impliedMiPerKwh
        }
        if next.charging.limitPercent == nil {
            merged.charging.limitPercent = prev.charging.limitPercent
        }
        if next.cabin.interiorTemp == nil {
            merged.cabin.interiorTemp = prev.cabin.interiorTemp
        }
        if next.cabin.exteriorTemp == nil {
            merged.cabin.exteriorTemp = prev.cabin.exteriorTemp
        }
        if next.chassis.odometerKm == nil {
            merged.chassis.odometerKm = prev.chassis.odometerKm
            merged.chassis.odometerMi = prev.chassis.odometerMi
        }
        return merged
    }

    // MARK: Formatting & Paint Cutout Resolution

    public static func primaryRangeKm(_ vehicle: LucidVehicle) -> Double? {
        vehicle.range.estimatedRangeKm ?? vehicle.range.epaRangeKm
    }

    public static func formattedDistance(km: Double?, unit: DistanceUnit, decimals: Int = 0) -> String {
        guard let km, km.isFinite else { return "--" }
        let val = unit == .miles ? km * kmToMi : km
        if decimals > 0 {
            return String(format: "%.\(decimals)f", val)
        }
        return String(Int(val.rounded()))
    }

    public static func formattedTemp(_ temp: LucidTemp?, unit: DistanceUnit, includeUnit: Bool = true) -> String {
        guard let c = temp?.c, c.isFinite else { return "--" }
        let suffix = includeUnit ? (unit == .miles ? "°F" : "°C") : "°"
        if unit == .miles {
            let f = temp?.f ?? celsiusToFahrenheit(c)
            return "\(Int(f.rounded()))\(suffix)"
        }
        return String(format: "%.1f%@", c, suffix)
    }

    public static func formattedTargetTemp(celsius: Double, unit: DistanceUnit, short: Bool = false) -> String {
        if unit == .miles {
            let f = Int(celsiusToFahrenheit(celsius).rounded())
            return short ? "\(f)°" : "\(f)°F"
        }
        return short ? String(format: "%.1f°", celsius) : String(format: "%.1f°C", celsius)
    }

    public static func formatPowerState(_ raw: String?) -> String {
        let s = (raw ?? "").uppercased()
        if s == "12" || s == "13" || s.contains("MONITOR") { return "Standby" }
        if s.contains("SLEEP_CHARGE") { return "Charging (Asleep)" }
        if s.contains("LIVE_CHARGE") { return "Charging" }
        if s.contains("SLEEP") { return "Asleep" }
        if s.contains("DRIVE") { return "Driving" }
        if s.contains("WINK") || s.contains("CLOUD") { return "Awake" }
        if s.contains("ACCESSORY") { return "Accessory" }
        return formatEnumLabel(raw)
    }

    public static func formatEnumLabel(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "--" }
        let prefixes = [
            "POWER_STATE_", "CHARGE_STATE_", "DOOR_STATE_", "LOCK_STATE_",
            "HVAC_POWER_", "HVAC_", "DEFROST_STATE_", "DEFROST_",
            "MAX_AC_STATE_", "CREATURE_COMFORT_MODE_", "STEERING_WHEEL_HEATER_LEVEL_",
            "SEAT_CLIMATE_MODE_", "RIDE_HEIGHT_STATUS_", "AIR_SUSPENSION_LEVEL_STATUS_",
            "SENTRY_STATE_", "SENTRY_ENABLEMENT_STATE_", "SENTRY_THREAT_", "SENTRY_USB_DRIVE_",
            "KEYFOB_BATTERY_STATUS_", "WALKAWAY_", "MIRROR_FOLD_STATE_", "ALL_WINDOW_POSITION_",
            "REAR_SEAT_CONFIG_", "BATTERY_PRECON_", "BATTERY_CELL_TYPE_", "BATTERY_PACK_TYPE_",
            "MODEL_VARIANT_", "EDITION_", "INTERNET_", "LTE_", "KEYLESS_DRIVING_",
            "ALARM_STATUS_", "ALARM_MODE_", "DRIVE_MODE_", "GEAR_"
        ]
        var cleaned = raw.uppercased()
        for prefix in prefixes where cleaned.hasPrefix(prefix) {
            cleaned = String(cleaned.dropFirst(prefix.count))
            break
        }
        let words = cleaned
            .replacingOccurrences(of: "_", with: " ")
            .lowercased()
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return words.isEmpty ? raw : words.joined(separator: " ")
    }

    public static func formatMinutes(_ minutes: Double?) -> String {
        guard let minutes, minutes.isFinite, minutes >= 0 else { return "--" }
        let total = Int(minutes.rounded())
        if total < 60 { return "\(total) min" }
        return "\(total / 60)h \(total % 60)m"
    }

    public static func resolveCutoutAssetName(
        for vehicle: LucidVehicle?,
        paintOverride: PaintOverride = .auto,
        appearanceOverride: AppearanceOverride = .auto
    ) -> String {
        let isPlatinum: Bool = {
            switch appearanceOverride {
            case .stealth: return false
            case .platinum: return true
            case .auto:
                let look = (vehicle?.config.look ?? "").uppercased()
                return look.contains("PLATINUM") || look == "1"
            }
        }()

        let paintKey: PaintOverride = {
            if paintOverride != .auto { return paintOverride }
            let raw = (vehicle?.config.paintColor ?? "").uppercased()
            if raw.contains("GREEN") || raw.contains("AURORA") || raw == "11" { return .green }
            if raw.contains("WHITE") || raw.contains("STELLAR") || raw == "2" { return .white }
            if raw.contains("GREY") || raw.contains("GRAY") || raw.contains("QUANTUM") || raw == "5" { return .grey }
            if raw.contains("TITANIUM") || raw.contains("SILVER") || raw.contains("LUNAR") || raw == "10" || raw == "4" { return .silver }
            if raw.contains("BRONZE") || raw.contains("GOLD") || raw.contains("SUPERNOVA") || raw == "12" || raw == "1" { return .bronze }
            return .green // Default to Aurora Green Gravity cutout when unspecified
        }()

        switch paintKey {
        case .green:
            return isPlatinum ? "gravity-green-platinum-cutout" : "gravity-green-stealth-cutout"
        case .white:
            return "gravity-white-cutout"
        case .grey:
            return "gravity-grey-cutout"
        case .silver:
            return "gravity-silver-cutout"
        case .bronze:
            return "gravity-bronze-cutout"
        case .black, .auto:
            return "gravity-hero-cutout"
        }
    }

    // MARK: Optimistic Local Mutations

    public static func applyingOptimisticCommand(
        _ command: String,
        params: [String: AnySendableValue] = [:],
        to vehicle: LucidVehicle
    ) -> LucidVehicle {
        var v = vehicle
        switch command {
        case "lock": v.body.doorLocks = "LOCKED"
        case "unlock": v.body.doorLocks = "UNLOCKED"
        case "frunk_open": v.body.frontCargo = "OPEN"
        case "frunk_close": v.body.frontCargo = "CLOSED"
        case "trunk_open": v.body.rearCargo = "OPEN"
        case "trunk_close": v.body.rearCargo = "CLOSED"
        case "charge_port_open": v.body.chargePort = "OPEN"
        case "charge_port_close": v.body.chargePort = "CLOSED"
        case "climate_on":
            v.hvac.power = "HVAC_PRECONDITION"
            v.hvac.preconditionStatus = "STILL_ACTIVE"
            v.hvac.keepClimateStatus = "KEEP_CLIMATE_STATUS_INACTIVE"
            if case let .double(c) = params["tempC"] {
                v.hvac.setTemp = LucidTemp.fromCelsius(c)
            }
        case "climate_keep":
            v.hvac.power = "HVAC_KEEP_TEMP"
            v.hvac.keepClimateStatus = "KEEP_CLIMATE_STATUS_ENABLED"
            v.hvac.preconditionStatus = "NOT_ACTIVE_PRECONDITION"
            if case let .double(c) = params["tempC"] {
                v.hvac.setTemp = LucidTemp.fromCelsius(c)
            }
        case "climate_off":
            v.hvac.power = "HVAC_OFF"
            v.hvac.preconditionStatus = "NOT_ACTIVE_PRECONDITION"
            v.hvac.keepClimateStatus = "KEEP_CLIMATE_STATUS_INACTIVE"
            v.hvac.maxAcStatus = "MAX_AC_STATE_OFF"
            v.hvac.defrost = "DEFROST_OFF"
        case "defrost_on": v.hvac.defrost = "DEFROST_ON"
        case "defrost_off": v.hvac.defrost = "DEFROST_OFF"
        case "max_ac_on": v.hvac.maxAcStatus = "MAX_AC_STATE_ON"
        case "max_ac_off": v.hvac.maxAcStatus = "MAX_AC_STATE_OFF"
        case "creature_comfort_on": v.hvac.creatureComfort = "CREATURE_COMFORT_MODE_ON"
        case "creature_comfort_off": v.hvac.creatureComfort = "CREATURE_COMFORT_MODE_OFF"
        case "battery_precon_on": v.battery.preconditioningStatus = "BATTERY_PRECON_ON"
        case "battery_precon_off": v.battery.preconditioningStatus = "BATTERY_PRECON_OFF"
        case "set_charge_limit":
            if case let .int(limit) = params["limitPercent"] {
                v.charging.limitPercent = limit
            }
        case "set_ac_current_limit":
            if case let .int(amps) = params["amps"] {
                v.charging.activeAcCurrentLimit = amps
            }
        case "charge_start":
            v.charging.state = "CHARGING"
            if (v.charging.rateKw ?? 0) <= 0 {
                v.charging.rateKw = 11.4
                v.charging.rateMph = 34
                v.charging.minutesRemaining = 95
            }
        case "charge_stop":
            v.charging.state = "STOPPED"
            v.charging.rateKw = 0
            v.charging.rateMph = 0
            v.charging.minutesRemaining = nil
        case "steering_heater":
            if case let .int(level) = params["level"] {
                v.hvac.steeringHeaterLevel = level == 0
                    ? "STEERING_WHEEL_HEATER_LEVEL_OFF"
                    : "STEERING_WHEEL_HEATER_LEVEL_\(level)"
            }
        case "ride_height":
            if case let .string(level) = params["level"] {
                v.body.rideHeight = "RIDE_HEIGHT_STATUS_\(level.uppercased())"
            }
        case "alarm_on":
            v.system.alarmMode = "ALARM_ON"
        case "alarm_silent":
            v.system.alarmMode = "ALARM_SILENT"
        case "alarm_off":
            v.system.alarmMode = "ALARM_OFF"
            v.system.alarmStatus = "ALARM_DISARMED"
        case "sentry_on":
            v.sentry.isActive = true
            v.sentry.enablement = "SENTRY_STATE_ENABLED"
        case "sentry_off":
            v.sentry.isActive = false
            v.sentry.enablement = "SENTRY_STATE_DISABLED"
        case "sentry_deterrence_on":
            v.sentry.enhancedDeterrence = "ENHANCED_DETERRENCE_ENABLED"
        case "sentry_deterrence_off":
            v.sentry.enhancedDeterrence = "ENHANCED_DETERRENCE_DISABLED"
        case "keyless_driving_on":
            v.system.keylessDriving = "KEYLESS_DRIVING_ON"
        case "keyless_driving_off":
            v.system.keylessDriving = "KEYLESS_DRIVING_OFF"
        case "windows_vent":
            v.body.allWindows = "ALL_WINDOW_POSITION_OPEN"
        case "windows_close":
            v.body.allWindows = "ALL_WINDOW_POSITION_CLOSED"
        case "wakeup":
            v.system.powerState = "POWER_STATE_WINK"
        case "seat_climate":
            var seats = v.hvac.seats ?? VehicleSeatClimate()
            if case let .string(m) = params["driverHeat"] { seats.driverHeatBack = "SEAT_CLIMATE_MODE_\(m.uppercased())" }
            if case let .string(m) = params["driverVent"] { seats.driverVentBack = "SEAT_CLIMATE_MODE_\(m.uppercased())" }
            if case let .string(m) = params["passengerHeat"] { seats.passengerHeatBack = "SEAT_CLIMATE_MODE_\(m.uppercased())" }
            if case let .string(m) = params["passengerVent"] { seats.passengerVentBack = "SEAT_CLIMATE_MODE_\(m.uppercased())" }
            if case let .string(m) = params["rearLeftHeat"] { seats.rearLeftHeat = "SEAT_CLIMATE_MODE_\(m.uppercased())" }
            if case let .string(m) = params["rearCenterHeat"] { seats.rearCenterHeat = "SEAT_CLIMATE_MODE_\(m.uppercased())" }
            if case let .string(m) = params["rearRightHeat"] { seats.rearRightHeat = "SEAT_CLIMATE_MODE_\(m.uppercased())" }
            v.hvac.seats = seats
        default:
            break
        }
        return v
    }
}

// MARK: - Type-Safe JSON Value for Command Params

public enum AnySendableValue: Codable, Hashable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let b = try? container.decode(Bool.self) { self = .bool(b); return }
        if let i = try? container.decode(Int.self) { self = .int(i); return }
        if let d = try? container.decode(Double.self) { self = .double(d); return }
        if let s = try? container.decode(String.self) { self = .string(s); return }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported param value")
    }
}
