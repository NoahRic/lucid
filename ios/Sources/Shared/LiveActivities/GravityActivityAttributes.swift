import ActivityKit
import Foundation

public enum GravityActivityMode: String, Codable, Hashable, Sendable {
    case charging
    case preconditioning
    case chargingAndPreconditioning
    case keylessDrive
    case chargeComplete
}

public struct GravityActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var mode: GravityActivityMode
        public var socPercent: Int
        public var estimatedRangeValue: String
        public var distanceUnit: String
        public var chargeLimitPercent: Int?
        public var isColdBattery: Bool
        public var coldUnavailablePercent: Double

        // Charging telemetry
        public var chargeRateKw: Double
        public var chargeRateSpeedLabel: String
        public var minutesRemaining: Int?
        public var estimatedFinishDate: Date?
        public var sessionAddedLabel: String?

        // Cabin preconditioning telemetry
        public var climateDirection: ClimateDirection
        public var interiorTempLabel: String
        public var exteriorTempLabel: String
        public var targetTempLabel: String

        // Keyless Drive 2-minute window
        public var keylessDriveDeadline: Date?

        public var updatedAt: Date

        public init(
            mode: GravityActivityMode,
            socPercent: Int,
            estimatedRangeValue: String,
            distanceUnit: String,
            chargeLimitPercent: Int?,
            isColdBattery: Bool,
            coldUnavailablePercent: Double,
            chargeRateKw: Double,
            chargeRateSpeedLabel: String,
            minutesRemaining: Int?,
            estimatedFinishDate: Date?,
            sessionAddedLabel: String?,
            climateDirection: ClimateDirection,
            interiorTempLabel: String,
            exteriorTempLabel: String,
            targetTempLabel: String,
            keylessDriveDeadline: Date? = nil,
            updatedAt: Date = Date()
        ) {
            self.mode = mode
            self.socPercent = socPercent
            self.estimatedRangeValue = estimatedRangeValue
            self.distanceUnit = distanceUnit
            self.chargeLimitPercent = chargeLimitPercent
            self.isColdBattery = isColdBattery
            self.coldUnavailablePercent = coldUnavailablePercent
            self.chargeRateKw = chargeRateKw
            self.chargeRateSpeedLabel = chargeRateSpeedLabel
            self.minutesRemaining = minutesRemaining
            self.estimatedFinishDate = estimatedFinishDate
            self.sessionAddedLabel = sessionAddedLabel
            self.climateDirection = climateDirection
            self.interiorTempLabel = interiorTempLabel
            self.exteriorTempLabel = exteriorTempLabel
            self.targetTempLabel = targetTempLabel
            self.keylessDriveDeadline = keylessDriveDeadline
            self.updatedAt = updatedAt
        }
    }

    public var vehicleId: String
    public var vehicleName: String
    public var cutoutAssetName: String

    public init(vehicleId: String, vehicleName: String, cutoutAssetName: String) {
        self.vehicleId = vehicleId
        self.vehicleName = vehicleName
        self.cutoutAssetName = cutoutAssetName
    }
}

public extension GravityActivityAttributes.ContentState {
    static func from(
        vehicle: LucidVehicle,
        prefs: LucidPreferences,
        keylessDriveDeadline: Date? = SharedStore.shared.keylessDriveDeadline,
        now: Date = Date()
    ) -> GravityActivityAttributes.ContentState? {
        // Never show a Live Activity while the Gravity is being driven (prevents CarPlay clutter)
        if VehicleTelemetryRules.isDriving(vehicle) {
            return nil
        }

        let activeKeylessDeadline: Date? = {
            guard let d = keylessDriveDeadline, d > now else { return nil }
            return d
        }()

        let charging = VehicleTelemetryRules.isCharging(vehicle)
        let climate = VehicleTelemetryRules.isRemoteClimateActive(vehicle)
        guard activeKeylessDeadline != nil || charging || climate else { return nil }

        let mode: GravityActivityMode
        if activeKeylessDeadline != nil {
            mode = .keylessDrive
        } else if charging && climate {
            mode = .chargingAndPreconditioning
        } else if charging {
            mode = .charging
        } else {
            mode = .preconditioning
        }

        let unit = prefs.unit
        let soc = VehicleTelemetryRules.flooredSoC(vehicle) ?? 0
        let rangeStr = VehicleTelemetryRules.formattedDistance(
            km: VehicleTelemetryRules.primaryRangeKm(vehicle),
            unit: unit
        )
        let rateKw = vehicle.charging.rateKw ?? 0
        let rateMph = vehicle.charging.rateMph ?? 0
        let speedNum = unit == .miles
            ? Int(rateMph.rounded())
            : Int((rateMph / VehicleTelemetryRules.kmToMi).rounded())
        let speedLabel = "\(speedNum) \(unit.rawValue)/h"

        let minsRem = vehicle.charging.minutesRemaining.map { Int($0.rounded()) }
        let finishDate: Date? = {
            guard let minsRem, minsRem > 0 else { return nil }
            return now.addingTimeInterval(TimeInterval(minsRem * 60))
        }()

        let sessionLabel: String? = {
            guard let kwh = vehicle.charging.sessionKwh, kwh > 0 else { return nil }
            let mi = vehicle.charging.sessionMi ?? 0
            let dist = unit == .miles
                ? "\(Int(mi.rounded())) mi"
                : "\(Int((mi / VehicleTelemetryRules.kmToMi).rounded())) km"
            return String(format: "+%.1f kWh (%@)", kwh, dist)
        }()

        let targetC = VehicleTelemetryRules.resolvedTargetTempC(for: vehicle, preferredTargetC: prefs.targetTempC)
        let dir = VehicleTelemetryRules.climateDirection(for: vehicle, targetTempC: targetC, unit: unit)
        let inTemp = VehicleTelemetryRules.formattedTemp(vehicle.cabin.interiorTemp, unit: unit)
        let outTemp = vehicle.cabin.exteriorTempGlitch == true
            ? "--"
            : VehicleTelemetryRules.formattedTemp(vehicle.cabin.exteriorTemp, unit: unit)
        let targetTemp = VehicleTelemetryRules.formattedTargetTemp(celsius: targetC, unit: unit)

        return GravityActivityAttributes.ContentState(
            mode: mode,
            socPercent: soc,
            estimatedRangeValue: rangeStr,
            distanceUnit: unit.rawValue,
            chargeLimitPercent: VehicleTelemetryRules.visibleChargeLimitPercent(vehicle),
            isColdBattery: VehicleTelemetryRules.isColdBattery(vehicle),
            coldUnavailablePercent: VehicleTelemetryRules.coldUnavailableBarPercent(vehicle),
            chargeRateKw: rateKw,
            chargeRateSpeedLabel: speedLabel,
            minutesRemaining: minsRem,
            estimatedFinishDate: finishDate,
            sessionAddedLabel: sessionLabel,
            climateDirection: dir,
            interiorTempLabel: inTemp,
            exteriorTempLabel: outTemp,
            targetTempLabel: targetTemp,
            keylessDriveDeadline: activeKeylessDeadline,
            updatedAt: now
        )
    }

    /// Final Lock Screen summary banner shown briefly (15 min) after charging hits the limit,
    /// while immediately clearing the Dynamic Island pill.
    static func chargeCompleteBanner(
        vehicle: LucidVehicle,
        prefs: LucidPreferences,
        now: Date = Date()
    ) -> GravityActivityAttributes.ContentState {
        let unit = prefs.unit
        let soc = VehicleTelemetryRules.flooredSoC(vehicle) ?? 0
        let rangeStr = VehicleTelemetryRules.formattedDistance(
            km: VehicleTelemetryRules.primaryRangeKm(vehicle),
            unit: unit
        )
        let sessionLabel: String? = {
            guard let kwh = vehicle.charging.sessionKwh, kwh > 0 else { return nil }
            let mi = vehicle.charging.sessionMi ?? 0
            let dist = unit == .miles
                ? "\(Int(mi.rounded())) mi"
                : "\(Int((mi / VehicleTelemetryRules.kmToMi).rounded())) km"
            return String(format: "+%.1f kWh (%@)", kwh, dist)
        }()
        let targetC = VehicleTelemetryRules.resolvedTargetTempC(for: vehicle, preferredTargetC: prefs.targetTempC)
        let dir = VehicleTelemetryRules.climateDirection(for: vehicle, targetTempC: targetC, unit: unit)

        return GravityActivityAttributes.ContentState(
            mode: .chargeComplete,
            socPercent: soc,
            estimatedRangeValue: rangeStr,
            distanceUnit: unit.rawValue,
            chargeLimitPercent: vehicle.charging.limitPercent,
            isColdBattery: VehicleTelemetryRules.isColdBattery(vehicle),
            coldUnavailablePercent: VehicleTelemetryRules.coldUnavailableBarPercent(vehicle),
            chargeRateKw: 0,
            chargeRateSpeedLabel: "Complete",
            minutesRemaining: nil,
            estimatedFinishDate: nil,
            sessionAddedLabel: sessionLabel,
            climateDirection: dir,
            interiorTempLabel: VehicleTelemetryRules.formattedTemp(vehicle.cabin.interiorTemp, unit: unit),
            exteriorTempLabel: vehicle.cabin.exteriorTempGlitch == true
                ? "--"
                : VehicleTelemetryRules.formattedTemp(vehicle.cabin.exteriorTemp, unit: unit),
            targetTempLabel: VehicleTelemetryRules.formattedTargetTemp(celsius: targetC, unit: unit),
            keylessDriveDeadline: nil,
            updatedAt: now
        )
    }
}
