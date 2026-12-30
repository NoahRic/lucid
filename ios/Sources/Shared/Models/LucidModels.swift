import Foundation

// MARK: - Temperature & Pressure Value Objects

public struct LucidTemp: Codable, Hashable, Sendable {
    public let c: Double?
    public let f: Double?

    public init(c: Double?, f: Double?) {
        self.c = c
        self.f = f
    }

    public static func fromCelsius(_ c: Double) -> LucidTemp {
        LucidTemp(c: (c * 10).rounded() / 10, f: ((c * 9.0 / 5.0 + 32.0) * 10).rounded() / 10)
    }

    public var effectiveFahrenheit: Double? {
        if let f { return f }
        if let c { return c * 9.0 / 5.0 + 32.0 }
        return nil
    }
}

public struct LucidPressure: Codable, Hashable, Sendable {
    public let bar: Double?
    public let psi: Double?

    public init(bar: Double?, psi: Double?) {
        self.bar = bar
        self.psi = psi
    }
}

// MARK: - Auth & Session

public enum LucidRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case us
    case eu
    case sa
    case me

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .us: return "North America (US)"
        case .eu: return "Europe (EU)"
        case .sa: return "Saudi Arabia (SA)"
        case .me: return "Middle East (ME)"
        }
    }
}

public struct LucidSession: Codable, Hashable, Sendable {
    public var idToken: String
    public var refreshToken: String
    public var gigyaJwt: String?
    public var expiryTimeSec: Double

    public init(idToken: String, refreshToken: String, gigyaJwt: String? = nil, expiryTimeSec: Double) {
        self.idToken = idToken
        self.refreshToken = refreshToken
        self.gigyaJwt = gigyaJwt
        self.expiryTimeSec = expiryTimeSec
    }
}

public struct LucidUserProfile: Codable, Hashable, Sendable {
    public let firstName: String
    public let lastName: String
    public let email: String
    public let photoUrl: String?

    public var fullName: String {
        [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// MARK: - Vehicle Payload (Normalized by lucidClient.js)

public struct LucidVehicle: Codable, Hashable, Identifiable, Sendable {
    public var id: String { vehicleId }

    public let vehicleId: String
    public let accessLevel: String?
    public var bmsSentinel: Bool?
    public var config: VehicleConfig
    public var range: VehicleRange
    public var battery: VehicleBattery
    public var charging: VehicleCharging
    public var cabin: VehicleCabin
    public var hvac: VehicleHVAC
    public var body: VehicleBody
    public var chassis: VehicleChassis
    public var gps: VehicleGPS
    public var sentry: VehicleSentry
    public var softwareUpdate: VehicleSoftwareUpdate
    public var system: VehicleSystem

    public init(
        vehicleId: String,
        accessLevel: String? = nil,
        bmsSentinel: Bool? = false,
        config: VehicleConfig,
        range: VehicleRange,
        battery: VehicleBattery,
        charging: VehicleCharging,
        cabin: VehicleCabin,
        hvac: VehicleHVAC,
        body: VehicleBody,
        chassis: VehicleChassis,
        gps: VehicleGPS,
        sentry: VehicleSentry,
        softwareUpdate: VehicleSoftwareUpdate,
        system: VehicleSystem
    ) {
        self.vehicleId = vehicleId
        self.accessLevel = accessLevel
        self.bmsSentinel = bmsSentinel
        self.config = config
        self.range = range
        self.battery = battery
        self.charging = charging
        self.cabin = cabin
        self.hvac = hvac
        self.body = body
        self.chassis = chassis
        self.gps = gps
        self.sentry = sentry
        self.softwareUpdate = softwareUpdate
        self.system = system
    }
}

public struct VehicleConfig: Codable, Hashable, Sendable {
    public var vin: String?
    public var model: String?
    public var variant: String?
    public var nickname: String?
    public var paintColor: String?
    public var interior: String?
    public var wheels: String?
    public var look: String?
    public var roof: String?
    public var rearSeatConfig: String?
    public var batteryType: String?
    public var edition: String?
    public var frunkStrut: String?
    public var emaId: String?
    public var countryCode: String?
}

public struct VehicleRange: Codable, Hashable, Sendable {
    public var estimatedRangeKm: Double?
    public var estimatedRangeMi: Double?
    public var epaRangeKm: Double?
    public var epaRangeMi: Double?
    public var unavailableRangeKm: Double?
    public var unavailableRangeMi: Double?
    public var fullEstimatedRangeMi: Double?
    public var fullEpaRangeMi: Double?
    public var impliedMiPerKwh: Double?
}

public struct VehicleBattery: Codable, Hashable, Sendable {
    public var chargePercent: Double?
    public var kwhr: Double?
    public var capacityKwhr: Double?
    public var healthLevel: Double?
    public var healthWarning: String?
    public var lowChargeWarning: String?
    public var criticalChargeWarning: String?
    public var unavailableChargePercent: Double?
    public var preconditioningStatus: String?
    public var preconditioningTimeRemaining: Double?
    public var cellType: String?
    public var packType: String?
    public var maxCellTemp: LucidTemp?
    public var minCellTemp: LucidTemp?
    public var coldBattery: Bool?
    public var bmuVersion: String?
}

public struct VehicleCharging: Codable, Hashable, Sendable {
    public var state: String?
    public var energyType: String?
    public var sessionMi: Double?
    public var sessionKwh: Double?
    public var minutesRemaining: Double?
    public var limitPercent: Int?
    public var cableLock: String?
    public var rateKw: Double?
    public var rateMph: Double?
    public var portPowerKw: Double?
    public var scheduledState: String?
    public var activeAcCurrentLimit: Int?
    public var energyAcCurrentLimit: Int?
    public var requestedAcCurrentLimit: Int?
    public var eaPncStatus: String?
    public var dischargeSoeLimit: Double?
}

public struct VehicleCabin: Codable, Hashable, Sendable {
    public var interiorTemp: LucidTemp?
    public var exteriorTemp: LucidTemp?
    public var exteriorTempGlitch: Bool?
}

public struct VehicleHVAC: Codable, Hashable, Sendable {
    public var power: String?
    public var defrost: String?
    public var preconditionStatus: String?
    public var keepClimateStatus: String?
    public var keepClimateCondition: String? = nil
    public var maxAcStatus: String?
    public var setTemp: LucidTemp?
    public var syncSet: String? = nil
    public var rearWindowHeating: String? = nil
    public var hvacLimited: String? = nil
    public var steeringHeater: String?
    public var steeringHeaterLevel: String?
    public var creatureComfort: String?
    public var seats: VehicleSeatClimate?
}

public struct VehicleSeatClimate: Codable, Hashable, Sendable {
    public var driverHeatBack: String?
    public var driverHeatCushion: String?
    public var driverVentBack: String?
    public var driverVentCushion: String?
    public var passengerHeatBack: String?
    public var passengerHeatCushion: String?
    public var passengerVentBack: String?
    public var passengerVentCushion: String?
    public var rearLeftHeat: String?
    public var rearCenterHeat: String?
    public var rearRightHeat: String?
}

public struct VehicleWindows: Codable, Hashable, Sendable {
    public var leftFront: String?
    public var leftRear: String?
    public var rightFront: String?
    public var rightRear: String?
}

public struct VehicleBody: Codable, Hashable, Sendable {
    public var doorLocks: String?
    public var frontCargo: String?
    public var rearCargo: String?
    public var frontLeftDoor: String?
    public var frontRightDoor: String?
    public var rearLeftDoor: String?
    public var rearRightDoor: String?
    public var chargePort: String?
    public var walkawayLock: String?
    public var keyfobBattery: String?
    public var allWindows: String?
    public var windows: VehicleWindows?
    public var mirrorFold: String?
    public var rideHeight: String?
    public var airSuspensionLevel: String?
}

public struct TireReading: Codable, Hashable, Sendable {
    public var pressure: LucidPressure?
    public var hardWarn: String?
    public var softWarn: String?

    public var hasWarning: Bool {
        (hardWarn?.uppercased().contains("ON") == true) ||
        (softWarn?.uppercased().contains("ON") == true)
    }
}

public struct VehicleTires: Codable, Hashable, Sendable {
    public var fl: TireReading?
    public var fr: TireReading?
    public var rl: TireReading?
    public var rr: TireReading?
}

public struct VehicleChassis: Codable, Hashable, Sendable {
    public var odometerKm: Double?
    public var odometerMi: Double?
    public var softwareVersion: String?
    public var headlights: String?
    public var speed: Double?
    public var tires: VehicleTires?
}

public struct VehicleGPS: Codable, Hashable, Sendable {
    public var latitude: Double?
    public var longitude: Double?
    public var elevationM: Double?
    public var heading: Double?
    public var positionTime: Double?
}

public struct VehicleSentry: Codable, Hashable, Sendable {
    public var enablement: String?
    public var threatLevel: String?
    public var usbDriveStatus: String?
    public var enhancedDeterrence: String?
    public var rangeCostPerDay: Double?
    public var remoteAlarm: String?
    public var isActive: Bool?
    public var inactiveReasons: [String]?
}

public struct VehicleSoftwareUpdate: Codable, Hashable, Sendable {
    public var versionAvailable: String?
    public var installDurationMinutes: Double?
    public var percentComplete: Double?
    public var state: String?
    public var availability: String?
    public var downloadStatus: String?
    public var scheduledStartTimeSec: Double?
}

public struct VehicleSystem: Codable, Hashable, Sendable {
    public var powerState: String?
    public var gearPosition: String?
    public var driveMode: String?
    public var alarmStatus: String?
    public var alarmMode: String?
    public var cloudConnection: String?
    public var keylessDriving: String?
    public var lowPowerMode: String?
    public var lteStatus: String?
    public var lteType: String?
    public var tcuSoftwareVersion: String?
    public var lastUpdatedMs: Double?
}

// MARK: - API Responses

public struct LoginResponse: Codable, Sendable {
    public let region: String?
    public let session: LucidSession
    public let userProfile: LucidUserProfile?
    public let vehicles: [LucidVehicle]
}

public struct RefreshVehiclesResponse: Codable, Sendable {
    public let session: LucidSession?
    public let vehicles: [LucidVehicle]
    public let source: String?
}

public struct CommandResponse: Codable, Sendable {
    public let ok: Bool?
    public let session: LucidSession?
}

public struct TokenRefreshResponse: Codable, Sendable {
    public let session: LucidSession
}

public struct ChargingScheduleInfo: Codable, Hashable, Sendable {
    public var schedule_on: Bool?
    public var start_time: String?
    public var end_time: String?
    public var weekday_on: Bool?
}

public struct OTAHistoryEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(version)-\(updateTime ?? "")" }
    public let version: String
    public let updateTime: String?
}

public struct ChargingRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: String { recordId.isEmpty ? "\(startTime ?? 0)-\(locationName ?? "")" : recordId }
    public let recordId: String
    public let startTime: Double?
    public let stopTime: Double?
    public let totalEnergyKwh: Double?
    public let chargeTimeSec: Double?
    public let idleTimeSec: Double?
    public let locationName: String?
    public let locationCity: String?

    enum CodingKeys: String, CodingKey {
        case recordId = "id"
        case startTime, stopTime, totalEnergyKwh, chargeTimeSec, idleTimeSec, locationName, locationCity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.recordId = (try? c.decodeIfPresent(String.self, forKey: .recordId)) ?? ""
        if let num = try? c.decodeIfPresent(Double.self, forKey: .startTime) {
            self.startTime = num
        } else if let str = try? c.decodeIfPresent(String.self, forKey: .startTime), let d = Double(str) {
            self.startTime = d
        } else {
            self.startTime = nil
        }
        if let num = try? c.decodeIfPresent(Double.self, forKey: .stopTime) {
            self.stopTime = num
        } else if let str = try? c.decodeIfPresent(String.self, forKey: .stopTime), let d = Double(str) {
            self.stopTime = d
        } else {
            self.stopTime = nil
        }
        self.totalEnergyKwh = try? c.decodeIfPresent(Double.self, forKey: .totalEnergyKwh)
        self.chargeTimeSec = try? c.decodeIfPresent(Double.self, forKey: .chargeTimeSec)
        self.idleTimeSec = try? c.decodeIfPresent(Double.self, forKey: .idleTimeSec)
        self.locationName = try? c.decodeIfPresent(String.self, forKey: .locationName)
        self.locationCity = try? c.decodeIfPresent(String.self, forKey: .locationCity)
    }

    public init(
        recordId: String = UUID().uuidString,
        startTime: Double?,
        stopTime: Double? = nil,
        totalEnergyKwh: Double?,
        chargeTimeSec: Double?,
        idleTimeSec: Double? = nil,
        locationName: String?,
        locationCity: String?
    ) {
        self.recordId = recordId
        self.startTime = startTime
        self.stopTime = stopTime
        self.totalEnergyKwh = totalEnergyKwh
        self.chargeTimeSec = chargeTimeSec
        self.idleTimeSec = idleTimeSec
        self.locationName = locationName
        self.locationCity = locationCity
    }
}

public struct VehicleDocuments: Codable, Hashable, Sendable {
    public let releaseNotesUrl: String?
    public let recallNoticeUrl: String?
}

public struct VehicleExtrasResponse: Codable, Hashable, Sendable {
    public let chargingSchedule: ChargingScheduleInfo?
    public let otaHistory: [OTAHistoryEntry]?
    public let chargingRecords: [ChargingRecord]?
    public let documents: VehicleDocuments?
    public let session: LucidSession?
}

// MARK: - User Preferences

public enum DistanceUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case miles = "mi"
    case kilometers = "km"

    public var id: String { rawValue }
    public var label: String { self == .miles ? "Miles (°F)" : "Kilometers (°C)" }
}

public enum AppThemePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum AppLayoutStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case singleHome
    case fourTabs

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .singleHome: return "Single Home (Tesla/Rivian)"
        case .fourTabs: return "4 Tabs (Cleaned Up)"
        }
    }
}

public enum PaintOverride: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case green
    case black
    case white
    case grey
    case silver
    case bronze

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .auto: return "Auto (from Vehicle)"
        case .green: return "Aurora Green"
        case .black: return "Abyss Black"
        case .white: return "Stellar White"
        case .grey: return "Quantum Grey"
        case .silver: return "Lunar Titanium"
        case .bronze: return "Supernova Bronze"
        }
    }
}

public enum AppearanceOverride: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case stealth
    case platinum

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .auto: return "Auto (from Vehicle)"
        case .stealth: return "Stealth"
        case .platinum: return "Platinum"
        }
    }
}

public struct LucidPreferences: Codable, Hashable, Sendable {
    public var unit: DistanceUnit
    public var autoRefresh: Bool
    public var autoWake: Bool
    public var wakeOnOpen: Bool
    public var paintOverride: PaintOverride
    public var appearanceOverride: AppearanceOverride
    public var theme: AppThemePreference
    public var targetTempC: Double
    public var layoutStyle: AppLayoutStyle
    public var notifyFastChargeNearLimit: Bool
    public var notifyChargeComplete: Bool
    public var homeApnsURL: String
    public var trendsHubURL: String

    public static var defaultHomeApnsURL: String {
        configuredPlistURL("HomeApnsDefaultURL")
    }

    public static var defaultTrendsHubURL: String {
        configuredPlistURL("TrendsHubDefaultURL")
    }

    private static func configuredPlistURL(_ key: String) -> String {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return "" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.contains("$(") { return "" }
        return trimmed
    }

    public init(
        unit: DistanceUnit,
        autoRefresh: Bool,
        autoWake: Bool,
        wakeOnOpen: Bool,
        paintOverride: PaintOverride,
        appearanceOverride: AppearanceOverride,
        theme: AppThemePreference,
        targetTempC: Double,
        layoutStyle: AppLayoutStyle = .singleHome,
        notifyFastChargeNearLimit: Bool = true,
        notifyChargeComplete: Bool = true,
        homeApnsURL: String = LucidPreferences.defaultHomeApnsURL,
        trendsHubURL: String = LucidPreferences.defaultTrendsHubURL
    ) {
        self.unit = unit
        self.autoRefresh = autoRefresh
        self.autoWake = autoWake
        self.wakeOnOpen = wakeOnOpen
        self.paintOverride = paintOverride
        self.appearanceOverride = appearanceOverride
        self.theme = theme
        self.targetTempC = targetTempC
        self.layoutStyle = layoutStyle
        self.notifyFastChargeNearLimit = notifyFastChargeNearLimit
        self.notifyChargeComplete = notifyChargeComplete
        self.homeApnsURL = homeApnsURL
        self.trendsHubURL = trendsHubURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LucidPreferences.default
        self.unit = (try? c.decodeIfPresent(DistanceUnit.self, forKey: .unit)) ?? d.unit
        self.autoRefresh = (try? c.decodeIfPresent(Bool.self, forKey: .autoRefresh)) ?? d.autoRefresh
        self.autoWake = (try? c.decodeIfPresent(Bool.self, forKey: .autoWake)) ?? d.autoWake
        self.wakeOnOpen = (try? c.decodeIfPresent(Bool.self, forKey: .wakeOnOpen)) ?? d.wakeOnOpen
        self.paintOverride = (try? c.decodeIfPresent(PaintOverride.self, forKey: .paintOverride)) ?? d.paintOverride
        self.appearanceOverride = (try? c.decodeIfPresent(AppearanceOverride.self, forKey: .appearanceOverride)) ?? d.appearanceOverride
        self.theme = (try? c.decodeIfPresent(AppThemePreference.self, forKey: .theme)) ?? d.theme
        self.targetTempC = (try? c.decodeIfPresent(Double.self, forKey: .targetTempC)) ?? d.targetTempC
        self.layoutStyle = (try? c.decodeIfPresent(AppLayoutStyle.self, forKey: .layoutStyle)) ?? .singleHome
        self.notifyFastChargeNearLimit = (try? c.decodeIfPresent(Bool.self, forKey: .notifyFastChargeNearLimit)) ?? true
        self.notifyChargeComplete = (try? c.decodeIfPresent(Bool.self, forKey: .notifyChargeComplete)) ?? true
        self.homeApnsURL = (try? c.decodeIfPresent(String.self, forKey: .homeApnsURL)) ?? LucidPreferences.defaultHomeApnsURL
        self.trendsHubURL = (try? c.decodeIfPresent(String.self, forKey: .trendsHubURL)) ?? LucidPreferences.defaultTrendsHubURL
    }

    public static var `default`: LucidPreferences {
        LucidPreferences(
            unit: .miles,
            autoRefresh: false,
            autoWake: true,
            wakeOnOpen: true,
            paintOverride: .auto,
            appearanceOverride: .auto,
            theme: .system,
            targetTempC: VehicleTelemetryRules.defaultClimateTempC,
            layoutStyle: .singleHome
        )
    }
}

// MARK: - Demo Vehicles (Aurora Green + Stealth Default)

public enum DemoScenario: String, CaseIterable, Identifiable, Sendable {
    case normal = "Parked (Aurora Green Stealth)"
    case charging = "Active DC Fast Charging"
    case preconditioning = "Cabin Preconditioning (Heating)"
    case coldBattery = "Cold-Soaked Battery (Snowflake)"

    public var id: String { rawValue }
}

public extension LucidVehicle {
    static func demo(_ scenario: DemoScenario = .normal) -> LucidVehicle {
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        var v = LucidVehicle(
            vehicleId: "demo-gravity-gt",
            accessLevel: "PRIMARY_OWNER",
            bmsSentinel: false,
            config: VehicleConfig(
                vin: "50EAG1GA7SA000412",
                model: "GRAVITY",
                variant: "GRAND_TOURING",
                nickname: "Gravity GT",
                paintColor: "AURORA_GREEN",
                interior: "TAHOE",
                wheels: "ORION",
                look: "STEALTH",
                roof: "GLASS_CANOPY",
                rearSeatConfig: "REAR_SEAT_CONFIG_7_SEAT",
                batteryType: "BATTERY_TYPE_22",
                edition: "EDITION_STANDARD",
                frunkStrut: "POWER_STRUT",
                emaId: "USLCDDEMO0001",
                countryCode: "US"
            ),
            range: VehicleRange(
                estimatedRangeKm: 492.4,
                estimatedRangeMi: 306.0,
                epaRangeKm: 550.4,
                epaRangeMi: 342.0,
                unavailableRangeKm: 0,
                unavailableRangeMi: 0,
                fullEstimatedRangeMi: 392,
                fullEpaRangeMi: 438,
                impliedMiPerKwh: 3.29
            ),
            battery: VehicleBattery(
                chargePercent: 78.7,
                kwhr: 93.1,
                capacityKwhr: 119.4,
                healthLevel: 99.6,
                healthWarning: "WARNING_OFF",
                lowChargeWarning: "WARNING_OFF",
                criticalChargeWarning: "WARNING_OFF",
                unavailableChargePercent: 0,
                preconditioningStatus: "BATTERY_PRECON_OFF",
                preconditioningTimeRemaining: nil,
                cellType: "BATTERY_CELL_TYPE_PANA_2170M",
                packType: "BATTERY_PACK_TYPE_UNKNOWN",
                maxCellTemp: LucidTemp(c: 22.5, f: 72.5),
                minCellTemp: LucidTemp(c: 20.8, f: 69.4),
                coldBattery: false,
                bmuVersion: "3.4.12"
            ),
            charging: VehicleCharging(
                state: "NOT_CONNECTED",
                energyType: "AC",
                sessionMi: 0,
                sessionKwh: 0,
                minutesRemaining: nil,
                limitPercent: 80,
                cableLock: "UNLOCKED",
                rateKw: 0,
                rateMph: 0,
                portPowerKw: 0,
                scheduledState: "SCHEDULED_CHARGE_OFF",
                activeAcCurrentLimit: 48,
                energyAcCurrentLimit: 48,
                requestedAcCurrentLimit: 48,
                eaPncStatus: "EA_PNC_STATUS_ENABLE",
                dischargeSoeLimit: 20
            ),
            cabin: VehicleCabin(
                interiorTemp: LucidTemp(c: 20.6, f: 69.1),
                exteriorTemp: LucidTemp(c: 13.3, f: 55.9),
                exteriorTempGlitch: false
            ),
            hvac: VehicleHVAC(
                power: "HVAC_OFF",
                defrost: "DEFROST_OFF",
                preconditionStatus: "HVAC_PRECONDITION_STATUS_NOT_ACTIVE_PRECONDITION",
                keepClimateStatus: "KEEP_CLIMATE_STATUS_INACTIVE",
                maxAcStatus: "MAX_AC_STATE_OFF",
                setTemp: LucidTemp.fromCelsius(VehicleTelemetryRules.defaultClimateTempC),
                steeringHeater: "STEERING_HEATER_STATUS_OFF",
                steeringHeaterLevel: "STEERING_WHEEL_HEATER_LEVEL_OFF",
                creatureComfort: "CREATURE_COMFORT_MODE_OFF",
                seats: VehicleSeatClimate(
                    driverHeatBack: "SEAT_CLIMATE_MODE_OFF",
                    driverHeatCushion: "SEAT_CLIMATE_MODE_OFF",
                    driverVentBack: "SEAT_CLIMATE_MODE_OFF",
                    driverVentCushion: "SEAT_CLIMATE_MODE_OFF",
                    passengerHeatBack: "SEAT_CLIMATE_MODE_OFF",
                    passengerHeatCushion: "SEAT_CLIMATE_MODE_OFF",
                    passengerVentBack: "SEAT_CLIMATE_MODE_OFF",
                    passengerVentCushion: "SEAT_CLIMATE_MODE_OFF",
                    rearLeftHeat: "SEAT_CLIMATE_MODE_OFF",
                    rearCenterHeat: "SEAT_CLIMATE_MODE_OFF",
                    rearRightHeat: "SEAT_CLIMATE_MODE_OFF"
                )
            ),
            body: VehicleBody(
                doorLocks: "LOCKED",
                frontCargo: "CLOSED",
                rearCargo: "CLOSED",
                frontLeftDoor: "CLOSED",
                frontRightDoor: "CLOSED",
                rearLeftDoor: "CLOSED",
                rearRightDoor: "CLOSED",
                chargePort: "CLOSED",
                walkawayLock: "WALKAWAY_ACTIVE",
                keyfobBattery: "KEYFOB_BATTERY_STATUS_SUFFICIENT",
                allWindows: "ALL_WINDOW_POSITION_CLOSED",
                windows: VehicleWindows(leftFront: "CLOSED", leftRear: "CLOSED", rightFront: "CLOSED", rightRear: "CLOSED"),
                mirrorFold: "MIRROR_FOLD_STATE_FOLDED_IN",
                rideHeight: "RIDE_HEIGHT_STATUS_STANDARD",
                airSuspensionLevel: "AIR_SUSPENSION_LEVEL_STATUS_IDLE"
            ),
            chassis: VehicleChassis(
                odometerKm: 5218.6,
                odometerMi: 3242.7,
                softwareVersion: "3.2.14",
                headlights: "LIGHTS_OFF",
                speed: 0,
                tires: VehicleTires(
                    fl: TireReading(pressure: LucidPressure(bar: 2.9, psi: 42.1), hardWarn: "WARNING_OFF", softWarn: "WARNING_OFF"),
                    fr: TireReading(pressure: LucidPressure(bar: 2.9, psi: 42.0), hardWarn: "WARNING_OFF", softWarn: "WARNING_OFF"),
                    rl: TireReading(pressure: LucidPressure(bar: 3.1, psi: 44.9), hardWarn: "WARNING_OFF", softWarn: "WARNING_OFF"),
                    rr: TireReading(pressure: LucidPressure(bar: 3.1, psi: 45.0), hardWarn: "WARNING_OFF", softWarn: "WARNING_OFF")
                )
            ),
            gps: VehicleGPS(
                latitude: 37.5485,
                longitude: -122.0586,
                elevationM: 18,
                heading: 214.5,
                positionTime: Date().timeIntervalSince1970 - 90
            ),
            sentry: VehicleSentry(
                enablement: "SENTRY_STATE_ENABLED",
                threatLevel: "SENTRY_THREAT_NO_THREAT",
                usbDriveStatus: "SENTRY_USB_DRIVE_CONNECTED",
                enhancedDeterrence: "ENHANCED_DETERRENCE_ENABLED",
                rangeCostPerDay: 9,
                remoteAlarm: "SENTRY_REMOTE_ALARM_OFF",
                isActive: true,
                inactiveReasons: []
            ),
            softwareUpdate: VehicleSoftwareUpdate(
                versionAvailable: "",
                installDurationMinutes: nil,
                percentComplete: nil,
                state: nil,
                availability: "UPDATE_AVAILABILITY_UNKNOWN",
                downloadStatus: nil,
                scheduledStartTimeSec: nil
            ),
            system: VehicleSystem(
                powerState: "POWER_STATE_SLEEP",
                gearPosition: "GEAR_PARK",
                driveMode: "DRIVE_MODE_SMOOTH",
                alarmStatus: "ALARM_STATUS_ARMED",
                alarmMode: "ALARM_MODE_ON",
                cloudConnection: "CLOUD_CONNECTION_CONNECTED",
                keylessDriving: "KEYLESS_DRIVING_OFF",
                lowPowerMode: "LOW_POWER_MODE_STATUS_INACTIVE",
                lteStatus: "INTERNET_CONNECTED",
                lteType: "LTE_4G",
                tcuSoftwareVersion: "3.2.14",
                lastUpdatedMs: nowMs - 45_000
            )
        )

        switch scenario {
        case .normal:
            break
        case .charging:
            v.system.powerState = "POWER_STATE_LIVE_CHARGE"
            v.battery.chargePercent = 64.8
            v.range.estimatedRangeKm = 408.8
            v.range.estimatedRangeMi = 254.0
            v.charging.state = "CHARGING"
            v.charging.energyType = "DC"
            v.charging.cableLock = "LOCKED"
            v.charging.rateKw = 186.4
            v.charging.rateMph = 562
            v.charging.minutesRemaining = 14
            v.charging.sessionKwh = 41.2
            v.charging.sessionMi = 136
            v.charging.limitPercent = 80
            v.body.chargePort = "OPEN"
        case .preconditioning:
            v.system.powerState = "POWER_STATE_WINK"
            v.cabin.interiorTemp = LucidTemp(c: 11.1, f: 52.0)
            v.cabin.exteriorTemp = LucidTemp(c: 6.1, f: 43.0)
            v.hvac.power = "HVAC_PRECONDITION"
            v.hvac.setTemp = LucidTemp.fromCelsius(VehicleTelemetryRules.defaultClimateTempC)
        case .coldBattery:
            v.battery.chargePercent = 71.9
            v.battery.minCellTemp = LucidTemp(c: 2.8, f: 37.0)
            v.battery.maxCellTemp = LucidTemp(c: 4.1, f: 39.4)
            v.battery.coldBattery = true
            v.range.estimatedRangeKm = 428.1
            v.range.estimatedRangeMi = 266.0
            v.range.unavailableRangeKm = 18.5
            v.range.unavailableRangeMi = 11.5
            v.cabin.exteriorTemp = LucidTemp(c: 1.5, f: 34.7)
            v.cabin.interiorTemp = LucidTemp(c: 8.3, f: 47.0)
        }

        return v
    }

    static var demoExtras: VehicleExtrasResponse {
        VehicleExtrasResponse(
            chargingSchedule: ChargingScheduleInfo(
                schedule_on: true,
                start_time: "22:00",
                end_time: "06:00",
                weekday_on: false
            ),
            otaHistory: [
                OTAHistoryEntry(version: "3.2.14", updateTime: "2026-11-18T08:12:00Z"),
                OTAHistoryEntry(version: "3.1.51", updateTime: "2026-09-24T06:40:00Z"),
                OTAHistoryEntry(version: "3.0.18", updateTime: "2026-07-02T05:15:00Z"),
            ],
            chargingRecords: [
                ChargingRecord(
                    startTime: Date().timeIntervalSince1970 - 86_400 * 5,
                    totalEnergyKwh: 64.2,
                    chargeTimeSec: 1680,
                    locationName: "Electrify America — Kettleman City",
                    locationCity: "CA"
                ),
                ChargingRecord(
                    startTime: Date().timeIntervalSince1970 - 86_400 * 14,
                    totalEnergyKwh: 51.8,
                    chargeTimeSec: 1320,
                    locationName: "Tesla Supercharger V4 — Gilroy",
                    locationCity: "CA"
                ),
            ],
            documents: VehicleDocuments(releaseNotesUrl: nil, recallNoticeUrl: nil),
            session: nil
        )
    }
}
