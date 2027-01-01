import LucidProto
import XCTest
@testable import LucidGravity

final class VehicleTelemetryRulesTests: XCTestCase {

    func testFlooredSoCPercentage() {
        var v = LucidVehicle.demo(.normal)
        v.battery.chargePercent = 78.99
        XCTAssertEqual(VehicleTelemetryRules.flooredSoC(v), 78)

        v.battery.chargePercent = 100.0
        XCTAssertEqual(VehicleTelemetryRules.flooredSoC(v), 100)

        v.battery.chargePercent = 0.4
        XCTAssertEqual(VehicleTelemetryRules.flooredSoC(v), 0)
    }

    func testColdBatterySnowflakeThresholds() {
        var v = LucidVehicle.demo(.normal)
        v.battery.coldBattery = false
        v.battery.minCellTemp = LucidTemp(c: 4.5, f: 40.1)
        v.range.unavailableRangeKm = 0
        XCTAssertTrue(VehicleTelemetryRules.isColdBattery(v), "min cell temp <= 4.5°C should trigger snowflake")

        v.battery.minCellTemp = LucidTemp(c: 6.0, f: 42.8)
        v.range.unavailableRangeKm = 0.5
        XCTAssertFalse(VehicleTelemetryRules.isColdBattery(v))

        v.range.unavailableRangeKm = 1.0
        XCTAssertTrue(VehicleTelemetryRules.isColdBattery(v), "unavailable range >= 1.0 km with cool cell temp should trigger snowflake")
    }

    func testChargeLimitTickOnlyBelow100() {
        var v = LucidVehicle.demo(.normal)
        v.charging.limitPercent = 100
        XCTAssertNil(VehicleTelemetryRules.visibleChargeLimitPercent(v), "Tick must be hidden at 100%")

        v.charging.limitPercent = 80
        XCTAssertEqual(VehicleTelemetryRules.visibleChargeLimitPercent(v), 80)

        v.charging.limitPercent = 40
        XCTAssertNil(VehicleTelemetryRules.visibleChargeLimitPercent(v), "Out-of-range limit < 50% hidden")
    }

    func testExactUnroundedCelsiusFor72FAndDeadband() {
        let exact72C = VehicleTelemetryRules.defaultClimateTempC
        XCTAssertEqual(exact72C, (72.0 - 32.0) * 5.0 / 9.0, accuracy: 1e-12)
        XCTAssertNotEqual(exact72C, 22.2, "Must send unrounded Celsius, not 22.2")

        var v = LucidVehicle.demo(.normal)
        v.cabin.exteriorTemp = LucidTemp.fromCelsius(exact72C) // Neutral ambient for base ±2°F deadband
        // Inside ±2°F deadband of 72°F (70°F, 72°F, 74°F) -> .on
        v.cabin.interiorTemp = LucidTemp.fromCelsius(VehicleTelemetryRules.fahrenheitToExactCelsius(70))
        XCTAssertEqual(VehicleTelemetryRules.climateDirection(for: v, targetTempC: exact72C, unit: .miles), .on)

        v.cabin.interiorTemp = LucidTemp.fromCelsius(VehicleTelemetryRules.fahrenheitToExactCelsius(74))
        XCTAssertEqual(VehicleTelemetryRules.climateDirection(for: v, targetTempC: exact72C, unit: .miles), .on)

        // Below 70°F -> .heating
        v.cabin.interiorTemp = LucidTemp.fromCelsius(VehicleTelemetryRules.fahrenheitToExactCelsius(69))
        XCTAssertEqual(VehicleTelemetryRules.climateDirection(for: v, targetTempC: exact72C, unit: .miles), .heating)

        // Above 74°F -> .cooling
        v.cabin.interiorTemp = LucidTemp.fromCelsius(VehicleTelemetryRules.fahrenheitToExactCelsius(75))
        XCTAssertEqual(VehicleTelemetryRules.climateDirection(for: v, targetTempC: exact72C, unit: .miles), .cooling)

        // Cool morning heating overshoot (+3°F above 72°F while 55°F outside) -> stays .on instead of falsely showing Cooling
        v.cabin.exteriorTemp = LucidTemp.fromCelsius(VehicleTelemetryRules.fahrenheitToExactCelsius(55))
        v.cabin.interiorTemp = LucidTemp.fromCelsius(VehicleTelemetryRules.fahrenheitToExactCelsius(75))
        XCTAssertEqual(VehicleTelemetryRules.climateDirection(for: v, targetTempC: exact72C, unit: .miles), .on)
        // True runaway (> +4.5°F) still shows .cooling
        v.cabin.interiorTemp = LucidTemp.fromCelsius(VehicleTelemetryRules.fahrenheitToExactCelsius(78))
        XCTAssertEqual(VehicleTelemetryRules.climateDirection(for: v, targetTempC: exact72C, unit: .miles), .cooling)
    }

    func testSkipWakeupWhenAlreadyAwake() {
        let now = Date()
        var v = LucidVehicle.demo(.normal)
        v.system.powerState = "POWER_STATE_WINK"
        v.system.lastUpdatedMs = now.timeIntervalSince1970 * 1000.0 - 10_000
        XCTAssertFalse(
            VehicleTelemetryRules.shouldAutoWake(for: v, command: "climate_on", autoWakePref: true, now: now),
            "Must skip WakeupVehicle when car is already awake and fresh"
        )

        v.system.powerState = "POWER_STATE_SLEEP"
        XCTAssertTrue(
            VehicleTelemetryRules.shouldAutoWake(for: v, command: "climate_on", autoWakePref: true, now: now),
            "Should wake when car is asleep"
        )

        v.system.powerState = "12"
        XCTAssertTrue(VehicleTelemetryRules.isIdleSleepPowerState(v.system.powerState))
        v.system.powerState = "13"
        XCTAssertTrue(VehicleTelemetryRules.isIdleSleepPowerState(v.system.powerState))
    }

    func testFilterGravityAsleepPhantomOpenClosures() {
        var v = LucidVehicle.demo(.normal)
        v.system.powerState = "POWER_STATE_12"
        v.charging.state = "NOT_CONNECTED"
        v.charging.cableLock = "UNLOCKED"
        v.body.chargePort = "OPEN"
        v.body.frontCargo = "OPEN"
        v.body.rearCargo = "OPEN"

        let (resolved, _) = VehicleTelemetryRules.resolveTrustedClosures(
            for: v,
            previousTrusted: nil,
            isDemo: false
        )
        XCTAssertFalse(resolved.isChargePortOpen, "Phantom-open charge port while asleep & unplugged must filter to CLOSED")
        XCTAssertFalse(resolved.isFrunkOpen, "Phantom-open frunk while asleep must filter to CLOSED")
        XCTAssertFalse(resolved.isTrunkOpen, "Phantom-open trunk while asleep must filter to CLOSED")

        // When awake, real OPEN readings pass through and update the trusted cache
        v.system.powerState = "POWER_STATE_WINK"
        let (awakeResolved, updatedCache) = VehicleTelemetryRules.resolveTrustedClosures(
            for: v,
            previousTrusted: nil,
            isDemo: false
        )
        XCTAssertTrue(awakeResolved.isChargePortOpen)
        XCTAssertTrue(awakeResolved.isFrunkOpen)
        XCTAssertTrue(awakeResolved.isTrunkOpen)
        XCTAssertNotNil(updatedCache)
    }

    func testAuroraGreenStealthCutoutResolution() {
        let v = LucidVehicle.demo(.normal)
        XCTAssertEqual(
            VehicleTelemetryRules.resolveCutoutAssetName(for: v),
            "gravity-green-stealth-cutout"
        )
        XCTAssertEqual(
            VehicleTelemetryRules.resolveCutoutAssetName(for: v, appearanceOverride: .platinum),
            "gravity-green-platinum-cutout"
        )
    }

    func testNormalizerExtractsGravityRangeProjectionAndFiltersBMSSentinel() {
        let rawValid: [String: Any] = [
            "vehicleId": "grav-1",
            "vehicleConfig": [
                "nickname": "My Gravity",
                "model": "MODEL_GRAVITY",
                "paintColor": "PAINT_COLOR_AURORA_GREEN",
                "look": "LOOK_STEALTH",
            ],
            "vehicleState": [
                "powerState": "POWER_STATE_SLEEP",
                "rangeProjection": ["estimatedRange": 500.0],
                "batteryState": [
                    "chargePercent": 82.9,
                    "remainingRange": 540.0,
                    "kwHr": 98.4,
                    "capacityKwHr": 119.0,
                    "minCellTemp": 3.5,
                    "unavailableRange": 6.2,
                ],
                "chargingState": [
                    "chargeLimitPercent": 80.0,
                ],
            ],
        ]
        let v = LucidTelemetryNormalizer.normalizeRawVehicle(rawValid)
        XCTAssertEqual(v.bmsSentinel, false)
        XCTAssertEqual(VehicleTelemetryRules.flooredSoC(v), 82)
        XCTAssertEqual(v.range.estimatedRangeKm ?? 0, 500.0, accuracy: 0.01)
        XCTAssertTrue(VehicleTelemetryRules.isColdBattery(v))
        XCTAssertEqual(VehicleTelemetryRules.visibleChargeLimitPercent(v), 80)

        // BMS sleep/wake sentinel (255% SoC / 65.535 kWh) must be rejected
        let rawSentinel: [String: Any] = [
            "vehicleId": "grav-1",
            "vehicleState": [
                "batteryState": [
                    "chargePercent": 255.0,
                    "capacityKwHr": 65.535,
                ],
            ],
        ]
        let s = LucidTelemetryNormalizer.normalizeRawVehicle(rawSentinel)
        XCTAssertEqual(s.bmsSentinel, true)
        XCTAssertNil(s.battery.chargePercent)
        XCTAssertNil(s.battery.capacityKwhr)
    }

    func testNormalizerConvertsProtobufVehicle() {
        var proto = Mobilegateway_Protos_Vehicle()
        proto.vehicleID = "proto-grav"
        proto.config.nickname = "Proto Gravity"
        proto.config.model = .gravity
        proto.config.paintColor = .auroraGreen
        proto.config.look = .stealth
        proto.state.power = .UNRECOGNIZED(12)
        proto.state.battery.chargePercent = 67.8
        proto.state.battery.remainingRange = 450.0
        proto.state.charging.chargeLimitPercent = 85.0
        proto.state.body.doorLocks = .locked
        proto.state.body.chargePort = .open

        let normalized = LucidTelemetryNormalizer.normalizeProtoVehicle(proto)
        XCTAssertEqual(normalized.vehicleId, "proto-grav")
        XCTAssertEqual(VehicleTelemetryRules.flooredSoC(normalized), 67)
        XCTAssertEqual(normalized.charging.limitPercent, 85)
        XCTAssertTrue(VehicleTelemetryRules.isIdleSleepPowerState(normalized.system.powerState))
        XCTAssertTrue(VehicleTelemetryRules.isLocked(normalized))

        // Unrecognized power state 12 + unplugged OPEN charge port must filter out as phantom-open
        let (closures, _) = VehicleTelemetryRules.resolveTrustedClosures(for: normalized, previousTrusted: nil)
        XCTAssertFalse(closures.isChargePortOpen)
    }

    func testDirectClientJWTExpiryDecoding() {
        // {"alg":"HS256"}.{"exp":1900000000}.sig
        let header = Data("{\"alg\":\"HS256\"}".utf8).base64EncodedString()
        let payload = Data("{\"exp\":1900000000}".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let token = "\(header).\(payload).sig"
        XCTAssertEqual(DirectLucidGRPCClient.jwtExpirySec(token), 1_900_000_000, accuracy: 0.1)
    }

    func testChargePortWakeSettleAndMonitorFilter() {
        let now = Date()
        var v = LucidVehicle.demo(.normal)
        v.charging.state = "NOT_CONNECTED"
        v.charging.cableLock = "UNLOCKED"
        v.body.chargePort = "OPEN"

        // 1) POWER_STATE_MONITOR (11) must suppress phantom-open charge port
        v.system.powerState = "POWER_STATE_MONITOR"
        let (monitorRes, _) = VehicleTelemetryRules.resolveTrustedClosures(for: v, previousTrusted: nil, now: now)
        XCTAssertFalse(monitorRes.isChargePortOpen)

        // 2) Awake WINK with bmsSentinel == true must suppress phantom-open charge port
        v.system.powerState = "POWER_STATE_WINK"
        v.bmsSentinel = true
        let (sentinelRes, _) = VehicleTelemetryRules.resolveTrustedClosures(for: v, previousTrusted: nil, now: now)
        XCTAssertFalse(sentinelRes.isChargePortOpen)

        // 3) Awake WINK within 15s post-wake settle window while unplugged must suppress phantom-open
        v.bmsSentinel = false
        let (settleRes, _) = VehicleTelemetryRules.resolveTrustedClosures(
            for: v,
            previousTrusted: nil,
            lastWakeDate: now.addingTimeInterval(-6),
            now: now
        )
        XCTAssertFalse(settleRes.isChargePortOpen)

        // 4) After 15s settle window while awake, real OPEN passes through
        let (settledRes, _) = VehicleTelemetryRules.resolveTrustedClosures(
            for: v,
            previousTrusted: nil,
            lastWakeDate: now.addingTimeInterval(-20),
            now: now
        )
        XCTAssertTrue(settledRes.isChargePortOpen)
    }

    func testDiagnosticsLogRedactsSensitiveFields() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("test-diag-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let log = LucidDiagnosticsLog(fileURL: tmp)
        log.record(
            category: "command",
            event: "climate_on",
            details: [
                "power": "POWER_STATE_SLEEP",
                "idToken": "secret-jwt-value",
                "vin": "50EAG1GA7SA000412",
                "latitude": "37.5485",
            ]
        )
        let recent = log.readRecent(limit: 10)
        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent[0].details["power"], "POWER_STATE_SLEEP")
        XCTAssertEqual(recent[0].details["idToken"], "[redacted]")
        XCTAssertEqual(recent[0].details["vin"], "[redacted]")
        XCTAssertEqual(recent[0].details["latitude"], "[redacted]")
    }

    func testLiveActivitySuppressedWhileDriving() {
        var v = LucidVehicle.demo(.preconditioning)
        XCTAssertNotNil(GravityActivityAttributes.ContentState.from(vehicle: v, prefs: .default))

        // Routine in-car driving HVAC_ON + POWER_STATE_DRIVE must not start a Live Activity
        v.system.powerState = "POWER_STATE_DRIVE"
        v.system.gearPosition = "GEAR_DRIVE"
        v.hvac.power = "HVAC_ON"
        XCTAssertNil(GravityActivityAttributes.ContentState.from(vehicle: v, prefs: .default))

        // Even parked with plain HVAC_ON (not remote preconditioning/keep), do not trigger Live Activity
        v.system.powerState = "POWER_STATE_ACCESSORY"
        v.system.gearPosition = "GEAR_PARK"
        v.hvac.power = "HVAC_ON"
        XCTAssertNil(GravityActivityAttributes.ContentState.from(vehicle: v, prefs: .default))
    }

    func testChargeCompleteAndDCFastChargeDetection() {
        XCTAssertTrue(VehicleTelemetryRules.isChargingState("CHARGE_STATE_CHARGING"))
        XCTAssertTrue(VehicleTelemetryRules.isChargingState("8"))
        XCTAssertFalse(VehicleTelemetryRules.isChargingState("CHARGE_STATE_CHARGING_END_OK"))
        XCTAssertFalse(VehicleTelemetryRules.isChargingState("CHARGE_STATE_CHARGING_PAUSED"))
        XCTAssertFalse(VehicleTelemetryRules.isChargingState("CHARGE_STATE_CHARGING_SCHEDULED"))
        XCTAssertFalse(VehicleTelemetryRules.isChargingState("CHARGE_STATE_DISCHARGING"))

        var v = LucidVehicle.demo(.charging)
        v.charging.state = "CHARGE_STATE_CHARGING_END_OK"
        v.battery.chargePercent = 80.2
        v.charging.limitPercent = 80
        v.charging.rateKw = 0
        v.charging.minutesRemaining = 0
        XCTAssertFalse(VehicleTelemetryRules.isCharging(v))
        XCTAssertTrue(VehicleTelemetryRules.isChargeComplete(v))
        XCTAssertNil(GravityActivityAttributes.ContentState.from(vehicle: v, prefs: .default))

        // At limit with 0 kW & 0 min remaining even if state hasn't flipped yet
        v.charging.state = "CHARGE_STATE_CHARGING"
        XCTAssertFalse(VehicleTelemetryRules.isCharging(v))
        XCTAssertTrue(VehicleTelemetryRules.isChargeComplete(v))

        // Active DC fast charging vs AC
        v.battery.chargePercent = 65.0
        v.charging.rateKw = 185.0
        v.charging.minutesRemaining = 12
        v.charging.energyType = "ENERGY_TYPE_DC"
        XCTAssertTrue(VehicleTelemetryRules.isCharging(v))
        XCTAssertTrue(VehicleTelemetryRules.isDCFastCharging(v))

        v.charging.energyType = "ENERGY_TYPE_AC"
        v.charging.rateKw = 8.6
        XCTAssertTrue(VehicleTelemetryRules.isCharging(v))
        XCTAssertFalse(VehicleTelemetryRules.isDCFastCharging(v))
    }

    func testMonitorPowerStateDoesNotSpamWakeup() {
        let now = Date()
        var v = LucidVehicle.demo(.normal)
        v.system.powerState = "POWER_STATE_MONITOR"
        v.system.lastUpdatedMs = now.timeIntervalSince1970 * 1000.0 - 15_000

        // Fresh MONITOR telemetry means unplugged Gravity is already awake -> skip WakeupVehicle
        XCTAssertFalse(VehicleTelemetryRules.isDeepSleepPowerState(v.system.powerState))
        XCTAssertTrue(VehicleTelemetryRules.isIdleSleepPowerState(v.system.powerState))
        XCTAssertFalse(
            VehicleTelemetryRules.shouldAutoWake(for: v, command: "climate_on", autoWakePref: true, now: now)
        )
        XCTAssertFalse(
            VehicleTelemetryRules.shouldWakeOnOpen(for: v, wakeOnOpenPref: true, lastWakeDate: nil, now: now)
        )

        // Stale MONITOR telemetry (> 3 min) still auto-wakes before an explicit command
        v.system.lastUpdatedMs = now.timeIntervalSince1970 * 1000.0 - 240_000
        XCTAssertTrue(
            VehicleTelemetryRules.shouldAutoWake(for: v, command: "climate_on", autoWakePref: true, now: now)
        )
        // But passive wakeOnOpen still does not wake MONITOR
        XCTAssertFalse(
            VehicleTelemetryRules.shouldWakeOnOpen(for: v, wakeOnOpenPref: true, lastWakeDate: nil, now: now)
        )

        // Deep SLEEP + stale telemetry + outside cooldown -> wakeOnOpen allowed when idle
        v.system.powerState = "POWER_STATE_SLEEP"
        v.hvac.power = "HVAC_OFF"
        v.hvac.preconditionStatus = "NOT_ACTIVE_PRECONDITION"
        XCTAssertTrue(
            VehicleTelemetryRules.shouldWakeOnOpen(for: v, wakeOnOpenPref: true, lastWakeDate: nil, now: now)
        )
        // Inside 180s cooldown -> blocked
        XCTAssertFalse(
            VehicleTelemetryRules.shouldWakeOnOpen(
                for: v,
                wakeOnOpenPref: true,
                lastWakeDate: now.addingTimeInterval(-60),
                now: now
            )
        )
        // Active climate -> never wakeOnOpen
        v.hvac.power = "HVAC_PRECONDITION"
        XCTAssertFalse(
            VehicleTelemetryRules.shouldWakeOnOpen(for: v, wakeOnOpenPref: true, lastWakeDate: nil, now: now)
        )
    }

    func testOptimisticClimateOffClearsPreconditionStatus() {
        var v = LucidVehicle.demo(.normal)
        v.hvac.power = "HVAC_PRECONDITION"
        v.hvac.preconditionStatus = "STILL_ACTIVE"
        v.hvac.keepClimateStatus = "KEEP_CLIMATE_STATUS_ENABLED"
        v.hvac.maxAcStatus = "MAX_AC_STATE_ON"
        v.hvac.defrost = "DEFROST_ON"
        XCTAssertTrue(VehicleTelemetryRules.isClimateActive(v))
        XCTAssertTrue(VehicleTelemetryRules.isRemoteClimateActive(v))

        let off = VehicleTelemetryRules.applyingOptimisticCommand("climate_off", to: v)
        XCTAssertFalse(VehicleTelemetryRules.isClimateActive(off))
        XCTAssertFalse(VehicleTelemetryRules.isRemoteClimateActive(off))
        XCTAssertEqual(off.hvac.power, "HVAC_OFF")
        XCTAssertEqual(off.hvac.preconditionStatus, "NOT_ACTIVE_PRECONDITION")
    }

    func testMonitorAllowsRealFrunkAndTrunkOpensWhileFilteringChargePort() {
        let now = Date()
        var v = LucidVehicle.demo(.normal)
        v.system.powerState = "POWER_STATE_MONITOR"
        v.charging.state = "NOT_CONNECTED"
        v.charging.cableLock = "UNLOCKED"
        v.body.chargePort = "OPEN"
        v.body.frontCargo = "OPEN"
        v.body.rearCargo = "AJAR"

        let (res, _) = VehicleTelemetryRules.resolveTrustedClosures(
            for: v,
            previousTrusted: nil,
            lastWakeDate: now.addingTimeInterval(-5),
            now: now
        )
        XCTAssertFalse(res.isChargePortOpen, "Unplugged MONITOR charge port must stay filtered")
        XCTAssertTrue(res.isFrunkOpen, "Real frunk OPEN in MONITOR must pass through even during wake settle")
        XCTAssertTrue(res.isTrunkOpen, "Real trunk AJAR in MONITOR must pass through even during wake settle")

        // UNKNOWN_CLOSURE_STATE in MONITOR falls back to prior trusted state instead of overwriting it
        v.body.frontCargo = "UNKNOWN_CLOSURE_STATE"
        let (unknownRes, _) = VehicleTelemetryRules.resolveTrustedClosures(
            for: v,
            previousTrusted: res,
            lastWakeDate: now.addingTimeInterval(-5),
            now: now
        )
        XCTAssertTrue(unknownRes.isFrunkOpen)
    }

    func testHaloSecureAlarmModeParsingAndOptimisticMutations() {
        var v = LucidVehicle.demo(.normal)
        v.sentry.isActive = false
        v.sentry.enablement = "ENABLEMENT_STATE_IDLE"
        XCTAssertFalse(VehicleTelemetryRules.isSentrySupported(v), "IDLE sentryState on Gravity must not surface dead Sentry toggles")

        v.system.alarmMode = "ALARM_ON"
        v.system.alarmStatus = "ALARM_ARMED"
        XCTAssertEqual(VehicleTelemetryRules.haloSecureMode(v), .soundAndNotification)
        XCTAssertTrue(VehicleTelemetryRules.isHaloSecureEnabled(v))
        XCTAssertTrue(VehicleTelemetryRules.isHaloSecureArmed(v))
        XCTAssertEqual(VehicleTelemetryRules.haloSecureSummaryLabel(v), "Halo Armed")

        let silent = VehicleTelemetryRules.applyingOptimisticCommand("alarm_silent", to: v)
        XCTAssertEqual(VehicleTelemetryRules.haloSecureMode(silent), .notificationOnly)
        XCTAssertEqual(VehicleTelemetryRules.haloSecureSummaryLabel(silent), "Halo Armed (Silent)")

        let off = VehicleTelemetryRules.applyingOptimisticCommand("alarm_off", to: v)
        XCTAssertEqual(VehicleTelemetryRules.haloSecureMode(off), .off)
        XCTAssertFalse(VehicleTelemetryRules.isHaloSecureEnabled(off))
        XCTAssertFalse(VehicleTelemetryRules.isHaloSecureArmed(off))
        XCTAssertEqual(VehicleTelemetryRules.haloSecureSummaryLabel(off), "Halo Off")

        let backOn = VehicleTelemetryRules.applyingOptimisticCommand("alarm_on", to: off)
        XCTAssertEqual(VehicleTelemetryRules.haloSecureMode(backOn), .soundAndNotification)
        XCTAssertEqual(VehicleTelemetryRules.haloSecureSummaryLabel(backOn), "Halo On")
    }
}
