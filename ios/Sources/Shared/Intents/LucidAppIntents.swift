import ActivityKit
import AppIntents
import Foundation
import WidgetKit

// MARK: - Shared Intent Action Executor (runs cleanly inside Widget Extension & Control Center)

public enum LucidIntentExecutor {
    public static func executeCommand(
        _ command: String,
        params: [String: AnySendableValue] = [:],
        forceAutoWake: Bool? = nil
    ) async {
        let store = SharedStore.shared
        let prefs = store.loadPreferences()
        guard let vehicle = store.currentVehicle() else { return }

        if store.isDemoMode {
            _ = store.updateCurrentVehicle { v in
                VehicleTelemetryRules.applyingOptimisticCommand(command, params: params, to: v)
            }
            if command == "keyless_driving_on" {
                store.keylessDriveDeadline = Date().addingTimeInterval(120)
            } else if command == "keyless_driving_off" {
                store.keylessDriveDeadline = nil
            }
            store.lastActionDate = Date()
            await syncWidgetsAndLiveActivities()
            return
        }

        guard let session = store.loadSession() else { return }
        let client = DirectLucidGRPCClient()

        let autoWake = forceAutoWake ?? VehicleTelemetryRules.shouldAutoWake(
            for: vehicle,
            command: command,
            autoWakePref: prefs.autoWake
        )

        store.setPendingCommand(command)
        WidgetCenter.shared.reloadTimelines(ofKind: "GravityHomeWidget")
        try? await Task.sleep(for: .milliseconds(120))

        defer {
            store.setPendingCommand(nil)
        }

        do {
            let response = try await client.sendCommand(
                session: session,
                region: store.region,
                vehicleId: vehicle.vehicleId,
                command: command,
                params: params,
                autoWake: autoWake
            )
            if let nextSession = response.session {
                store.saveSession(nextSession)
            }
            _ = store.updateCurrentVehicle { v in
                VehicleTelemetryRules.applyingOptimisticCommand(command, params: params, to: v)
            }
            if command == "keyless_driving_on" {
                store.keylessDriveDeadline = Date().addingTimeInterval(120)
            } else if command == "keyless_driving_off" {
                store.keylessDriveDeadline = nil
            }
            store.lastActionDate = Date()
            store.setPendingCommand(nil)
            await syncWidgetsAndLiveActivities()
        } catch {
            store.setPendingCommand(nil)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    public static func refreshNow() async {
        let store = SharedStore.shared

        if store.isDemoMode {
            _ = store.updateCurrentVehicle { v in
                var copy = v
                copy.system.lastUpdatedMs = Date().timeIntervalSince1970 * 1000.0
                return copy
            }
            store.lastActionDate = nil
            await syncWidgetsAndLiveActivities()
            return
        }

        guard let session = store.loadSession() else { return }
        let client = DirectLucidGRPCClient()

        // Passive refresh only — never call WakeupVehicle during background, widget, or Live Activity polls.
        do {
            let resp = try await client.fetchVehicles(session: session, region: store.region)
            if let nextSession = resp.session {
                store.saveSession(nextSession)
            }
            if !resp.vehicles.isEmpty {
                let prevById = Dictionary(uniqueKeysWithValues: store.loadVehicles().map { ($0.vehicleId, $0) })
                let merged = resp.vehicles.map { VehicleTelemetryRules.merge(previous: prevById[$0.vehicleId], next: $0) }
                store.saveVehicles(merged)
                if let current = store.currentVehicle() {
                    _ = store.resolveTrustedClosures(for: current)
                }
            }
            store.lastActionDate = nil
            await syncWidgetsAndLiveActivities()
        } catch {
            // Retain last valid telemetry
        }
    }

    public static func syncWidgetsAndLiveActivities() async {
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()

        let store = SharedStore.shared
        guard let vehicle = store.currentVehicle() else { return }
        let prefs = store.loadPreferences()
        await ChargeNotificationManager.evaluate(vehicle: vehicle, prefs: prefs, store: store)
        let activeState = GravityActivityAttributes.ContentState.from(vehicle: vehicle, prefs: prefs)

        let existing = Activity<GravityActivityAttributes>.activities
        if existing.isEmpty, let activeState, ActivityAuthorizationInfo().areActivitiesEnabled {
            let cutout = VehicleTelemetryRules.resolveCutoutAssetName(
                for: vehicle,
                paintOverride: prefs.paintOverride,
                appearanceOverride: prefs.appearanceOverride
            )
            let attrs = GravityActivityAttributes(
                vehicleId: vehicle.vehicleId,
                vehicleName: vehicle.config.nickname ?? "Lucid Gravity",
                cutoutAssetName: cutout
            )
            let stale = activeState.keylessDriveDeadline ?? Date().addingTimeInterval(15 * 60)
            if let pushAct = try? Activity<GravityActivityAttributes>.request(
                attributes: attrs,
                content: ActivityContent(state: activeState, staleDate: stale),
                pushType: .token
            ) {
                if let tokenData = pushAct.pushToken {
                    let hex = tokenData.map { String(format: "%02x", $0) }.joined()
                    await HomeApnsClient.registerLiveActivityToken(
                        activityId: pushAct.id,
                        pushTokenHex: hex,
                        vehicleId: vehicle.vehicleId
                    )
                }
            } else {
                _ = try? Activity<GravityActivityAttributes>.request(
                    attributes: attrs,
                    content: ActivityContent(state: activeState, staleDate: stale),
                    pushType: nil
                )
            }
            return
        }

        let isChargeComplete = VehicleTelemetryRules.isChargeComplete(vehicle) && !VehicleTelemetryRules.isDriving(vehicle)
        for activity in existing {
            if let activeState {
                let stale = activeState.keylessDriveDeadline ?? Date().addingTimeInterval(15 * 60)
                await activity.update(
                    ActivityContent(
                        state: activeState,
                        staleDate: stale
                    )
                )
                if let tokenData = activity.pushToken {
                    let hex = tokenData.map { String(format: "%02x", $0) }.joined()
                    await HomeApnsClient.registerLiveActivityToken(
                        activityId: activity.id,
                        pushTokenHex: hex,
                        vehicleId: vehicle.vehicleId
                    )
                }
            } else if isChargeComplete,
                      (activity.content.state.mode == .charging || activity.content.state.mode == .chargingAndPreconditioning) {
                let finalState = GravityActivityAttributes.ContentState.chargeCompleteBanner(
                    vehicle: vehicle,
                    prefs: prefs
                )
                await activity.end(
                    ActivityContent(state: finalState, staleDate: nil),
                    dismissalPolicy: .after(Date().addingTimeInterval(15 * 60))
                )
                await HomeApnsClient.unregisterLiveActivity(activityId: activity.id)
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
                await HomeApnsClient.unregisterLiveActivity(activityId: activity.id)
            }
        }
    }
}

// MARK: - Interactive Home Screen Widget & Live Activity AppIntents (No App Launch)

public struct ToggleLockIntent: AppIntent {
    public static let title: LocalizedStringResource = "Toggle Gravity Door Locks"
    public static let description = IntentDescription("Lock or unlock your Lucid Gravity inline without opening the app.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        guard let vehicle = SharedStore.shared.currentVehicle() else { return .result() }
        let locked = VehicleTelemetryRules.isLocked(vehicle)
        await LucidIntentExecutor.executeCommand(locked ? "unlock" : "lock")
        return .result()
    }
}

public struct ToggleClimateIntent: AppIntent {
    public static let title: LocalizedStringResource = "Toggle Gravity Climate"
    public static let description = IntentDescription("Start or stop Lucid Gravity cabin preconditioning inline.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        let store = SharedStore.shared
        guard let vehicle = store.currentVehicle() else { return .result() }
        let prefs = store.loadPreferences()
        let active = VehicleTelemetryRules.isClimateActive(vehicle)
        if active {
            await LucidIntentExecutor.executeCommand("climate_off")
        } else {
            // Exact unrounded Celsius (default 72°F -> (72 - 32) * 5 / 9)
            await LucidIntentExecutor.executeCommand(
                "climate_on",
                params: ["tempC": .double(prefs.targetTempC)]
            )
        }
        return .result()
    }
}

public struct StopClimateIntent: AppIntent {
    public static let title: LocalizedStringResource = "Stop Cabin Climate"
    public static let description = IntentDescription("Turn off Lucid Gravity cabin preconditioning.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        await LucidIntentExecutor.executeCommand("climate_off")
        return .result()
    }
}

public struct ToggleKeylessDriveIntent: AppIntent {
    public static let title: LocalizedStringResource = "Toggle Keyless Drive"
    public static let description = IntentDescription("Enable or disable Lucid Gravity Keyless Driving.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        let store = SharedStore.shared
        guard let vehicle = store.currentVehicle() else { return .result() }
        let active = store.keylessDriveDeadline != nil || VehicleTelemetryRules.isKeylessActive(vehicle)
        await LucidIntentExecutor.executeCommand(active ? "keyless_driving_off" : "keyless_driving_on")
        return .result()
    }
}

public struct RefreshVehicleIntent: AppIntent {
    public static let title: LocalizedStringResource = "Refresh Gravity Telemetry"
    public static let description = IntentDescription("Fetch the latest range, battery, and cabin telemetry.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        await LucidIntentExecutor.refreshNow()
        return .result()
    }
}

public struct ToggleFrunkIntent: AppIntent {
    public static let title: LocalizedStringResource = "Toggle Gravity Frunk"
    public static let description = IntentDescription("Open or close the Lucid Gravity power frunk.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult {
        let store = SharedStore.shared
        guard let vehicle = store.currentVehicle() else { return .result() }
        let closures = store.resolveTrustedClosures(for: vehicle)
        await LucidIntentExecutor.executeCommand(closures.isFrunkOpen ? "frunk_close" : "frunk_open")
        return .result()
    }
}

// MARK: - Control Center SetValueIntents (iOS 18+)

public struct SetLockControlIntent: SetValueIntent {
    public static let title: LocalizedStringResource = "Set Gravity Lock State"
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Unlocked")
    public var value: Bool

    public init() {}

    public func perform() async throws -> some IntentResult {
        await LucidIntentExecutor.executeCommand(value ? "unlock" : "lock")
        return .result()
    }
}

public struct SetClimateControlIntent: SetValueIntent {
    public static let title: LocalizedStringResource = "Set Gravity Climate"
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Climate On")
    public var value: Bool

    public init() {}

    public func perform() async throws -> some IntentResult {
        let prefs = SharedStore.shared.loadPreferences()
        if value {
            await LucidIntentExecutor.executeCommand(
                "climate_on",
                params: ["tempC": .double(prefs.targetTempC)]
            )
        } else {
            await LucidIntentExecutor.executeCommand("climate_off")
        }
        return .result()
    }
}

public struct SetKeylessControlIntent: SetValueIntent {
    public static let title: LocalizedStringResource = "Set Keyless Drive"
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Keyless Drive")
    public var value: Bool

    public init() {}

    public func perform() async throws -> some IntentResult {
        await LucidIntentExecutor.executeCommand(value ? "keyless_driving_on" : "keyless_driving_off")
        return .result()
    }
}
